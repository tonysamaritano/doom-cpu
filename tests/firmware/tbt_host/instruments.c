// Synthetic sensor fixtures for the native renderer only.
#include "indexed_frame.h"
#include "monitor.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void verify(bool ok, const char *what)
{
    if (!ok)
    {
        fprintf(stderr, "Failed %s\n", what);
        exit(EXIT_FAILURE);
    }
}
#define check(ok) verify((ok), #ok)

static const unsigned ms = TBT_CLOCK_MHZ * 1000;

static void accounting(void)
{
    struct run game;
    struct boundary b = {
        .retired = UINT32_MAX - 20, .epoch = 1, .samples = UINT32_MAX - 20};
    run_begin(&game, b);
    b.tick += 25 * ms;
    b.retired += 42;
    b.microjoules += 100000;
    b.core_uj += 12000;
    b.samples += 250;
    run_frame(&game, b, true);
    check(game.frames == 1 && game.retired == 42 && game.tenths_ms[0] == 250);
    check(game.hangar.metered && game.hangar.microjoules == 100000);

    // A long pause can span a counter wrap or a meter reset.
    b.tick += UINT64_C(1) << 35;
    b.epoch++;
    b.microjoules = 0;
    b.core_uj = 0;
    b.samples = 0;
    b.retired = 0;
    run_resume(&game, b);
    b.tick += 35 * ms;
    b.retired += 101;
    b.microjoules += 120000;
    b.core_uj += 15000;
    b.samples += 350;
    run_frame(&game, b, false);
    check(game.frames == 2 && game.retired == 143 && game.counted);
    check(game.play.metered && game.play.microjoules == 220000);
    check(game.hangar.samples == 250 && game.hangar.core_uj == 12000);
    check(game.play.samples == 600 && game.play.core_uj == 27000);
    check(game.play.ticks == 60 * ms && game.hangar.ticks == 25 * ms);

    // Neither a good later frame nor a partial total repairs a missing sample.
    b.epoch++;
    b.tick += ms;
    run_frame(&game, b, false);
    b.tick += ms;
    run_frame(&game, b, false);
    check(!game.play.metered && game.hangar.metered);
    run_begin(&game, b);
    check(!game.frames && !game.play.ticks && !game.hangar.ticks);
    b.microjoules--;
    b.tick += UINT64_C(1) << 32;
    run_frame(&game, b, true);
    check(!game.counted && !game.play.metered &&
          game.tenths_ms[0] == INT16_MAX);
}

static uint8_t frame[FRAME_SIZE], saved[FRAME_SIZE];

static void render(struct readings *r)
{
    for (enum instrument page = CORE; page < INSTRUMENTS; ++page)
    {
        if (!monitor_available(r, page))
            continue;
        enum instrument next = monitor_step(r, page, true);
        check(monitor_step(r, next, false) == page);
        for (int hold = 0; hold < 2; ++hold)
        {
            memset(frame, 255, sizeof(frame));
            monitor_draw(frame, r, page, hold);
            for (unsigned i = 0; i < FRAME_SIZE; ++i)
                check(frame[i] < monitor_colors());
            monitor_draw(saved, r, page, hold);
            check(memcmp(frame, saved, sizeof(frame)) == 0);
        }
    }
}

int main(void)
{
    accounting();
    struct readings r = {0};
    r.delta[CYCLES] = 1;
    check(monitor_step(&r, POWER, true) == CORE);
    render(&r);
    struct boundary b = {0};
    run_begin(&r.game, b);
    b.tick = 30 * ms;
    run_frame(&r.game, b, true);
    check(!r.game.play.metered);
    render(&r);

    struct sensors s = {.internal = true,
                        .die_tenths = -37,
                        .core_mv = 997,
                        .aux_mv = 1800,
                        .bram_mv = 999};
    power_observe(&r.power, &s);
    check(monitor_step(&r, POWER, true) == SILICON);
    render(&r);
    b.epoch = 1;
    run_begin(&r.game, b);
    s.input = s.core = true;
    s.input_mv = 5000;
    s.core_ma = 940;
    for (unsigned i = 0; i <= TRACE; ++i)
    {
        s.input_ma = 600 + i;
        s.die_tenths++;
        power_observe(&r.power, &s);
        b.tick += 25 * ms;
        b.microjoules += 25 * 5 * s.input_ma;
        run_frame(&r.game, b, true);
    }
    check(r.power.load.low == 3000 && r.power.load.high == 3000 + 5 * TRACE);
    check(r.power.milliwatts[0] == r.power.load.high);
    check(r.power.die.low == -37 && r.power.die.high == -36 + TRACE);
    check(monitor_step(&r, POWER, true) == RAILS);
    check(monitor_step(&r, SILICON, true) == PROFILE);
    render(&r);
    power_observe(&r.power, &(struct sensors){0});
    check(!r.power.thermal_count && !r.power.power_count);
    check(monitor_step(&r, POWER, true) == PROFILE);
    power_observe(&r.power, &s);
    check(r.power.load.low == r.power.load.high);
    check(r.power.die.low == r.power.die.high);
    render(&r);
    return 0;
}
