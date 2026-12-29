// Synthetic sensor fixtures for the native renderer only.
#include "devices.h"
#include "indexed_frame.h"
#include "irq_timer.h"
#include "lettering.h"
#include "meter_regs.h"
#include "monitor.h"
#include "soc.h"
#include "timer_scale.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void verify(bool ok, const char *what)
{
    if (!ok)
    {
        fprintf(stderr, "Failed %s\n", what);
        exit(EXIT_FAILURE);
    }
}
#define check(ok) verify((ok), #ok)

static const unsigned ms = IRQ_TIMER_HZ / 1000;

static void clocks(uint32_t hz)
{
    uint32_t start = UINT32_MAX - 17, base = start, fraction = 0;
    uint64_t ticks = 0, us = 0;
    for (unsigned i = 0; i < 20000; i++)
    {
        ticks += i < 1000 ? 1 : (i * 317u) % 1000000;
        us += rd32_load_delta(start + (uint32_t)ticks, &base, &fraction, hz,
                              1000000);
        check(us == ticks * 1000000 / hz);
        check(rd32_timer_us(ticks, hz) == us);
    }
    check(rd32_timer_us(UINT64_MAX, hz) ==
          (uint64_t)((__uint128_t)UINT64_MAX * 1000000 / hz));
}

uint32_t pins, meter_words[16];

void test_devices(void);

static void read_sensors(struct sensors *s)
{
    struct rd32_power sample;
    *s = devices_power(&sample) ? sample.sensors : (struct sensors){0};
}

static void conversion(void)
{
    struct boundary b = {0};
    struct sensors s = {0};
    meter_words[METER_EPOCH] = 42;
    rd32_energy_locked(&b);
    read_sensors(&s);
    check(!b.epoch && !s.input);
    pins = METER_SIGNATURE << 16;
    meter_words[METER_INPUT] = (512 << 12) | 3500;
    meter_words[METER_EXTERNAL] = 1024 << 12;
    meter_words[METER_CORE] = (1360 << 12) | 1365;
    meter_words[METER_DIE] = (2480 << 12) | 2457;
    read_sensors(&s);
    check(s.input && s.internal && s.core && !s.external);
    check(s.input_mv == 5118 && s.input_ma == 500);
    check(s.core_ma == 500 && s.core_mv == 1000);
    check(s.bram_mv == 996 && s.aux_mv == 1800);
    meter_words[METER_EXTERNAL] = (3072 << 12) | 2048;
    read_sensors(&s);
    check(s.external && s.external_mv == 8000 && s.core_ma == 1500);
    // Independently round the transfer function on both sides of zero.
    for (int raw = 0; raw < 4096; ++raw)
    {
        meter_words[METER_DIE] = raw << 12;
        read_sensors(&s);
        double tenths = raw * 5039.75 / 4096 - 2731.5;
        int expected = (int)(tenths + (tenths < 0 ? -0.5 : 0.5));
        if (s.die_tenths != expected)
            fprintf(stderr, "Die code %d gave %d, expected %d tenths C\n", raw,
                    s.die_tenths, expected);
        check(s.die_tenths == expected);
    }
    // A wide host product is an independent oracle for split guest math.
    uint64_t raw = UINT64_MAX;
    for (unsigned i = 0; i < 100000; ++i)
    {
        meter_words[METER_COUNT] = i;
        meter_words[METER_BOARD_LO] = meter_words[METER_CORE_LO] = raw;
        meter_words[METER_BOARD_HI] = meter_words[METER_CORE_HI] = raw >> 32;
        rd32_energy_locked(&b);
        check(b.epoch == 42 && b.samples == i);
        check(b.microjoules == ((__uint128_t)raw * 2396 + 8388608) / 16777216);
        check(b.core_uj == ((__uint128_t)raw * 600 + 8388608) / 16777216);
        raw = raw * UINT64_C(6364136223846793005) + 1;
    }
    meter_words[METER_EPOCH] = 0;
    s = (struct sensors){0};
    read_sensors(&s);
    check(!s.input && !s.internal);
}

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
    run_frame(&game, &b, true);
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
    run_frame(&game, &b, false);
    check(game.frames == 2 && game.retired == 143 && game.counted);
    check(game.play.metered && game.play.microjoules == 220000);
    check(game.hangar.samples == 250 && game.hangar.core_uj == 12000);
    check(game.play.samples == 600 && game.play.core_uj == 27000);
    check(game.play.ticks == 60 * ms && game.hangar.ticks == 25 * ms);

    // Consecutive frames advance the baseline even without a resume.
    b.tick += ms + ms / 20;
    b.microjoules += 512;
    b.core_uj += 29;
    run_frame(&game, &b, false);
    check(game.play.microjoules == 220512 && game.tenths_ms[2] == 11);
    b.core_uj--;
    run_frame(&game, &b, false);
    check(!game.play.metered);
    run_begin(&game, b);
    b.tick += ms;
    run_frame(&game, &b, true);
    // Neither a good later frame nor a partial total repairs a missing sample.
    b.epoch++;
    b.tick += ms;
    run_frame(&game, &b, false);
    b.tick += ms;
    run_frame(&game, &b, false);
    check(!game.play.metered && game.hangar.metered);
    run_begin(&game, b);
    check(!game.frames && !game.play.ticks && !game.hangar.ticks);
    b.microjoules--;
    b.tick += UINT64_C(1) << 32;
    run_frame(&game, &b, true);
    check(!game.counted && !game.play.metered &&
          game.tenths_ms[0] == INT16_MAX);
}

static uint8_t frame[FRAME_SIZE], saved[FRAME_SIZE];

uint64_t now, tick_step;
uint32_t counters[8], registers[4];

// Compare the actual ink at the expected coordinates, independently of the
// formatter and the code choosing each field. Zero is the background index.
static void expect(unsigned x, unsigned y, unsigned scale, const char *text)
{
    const unsigned height = scale == 3 ? 28 : scale == 2 ? 10 : 7;
    for (const char *s = text; *s; ++s)
    {
        bool point = scale == 3 && *s == '.';
        unsigned width = point ? 7 : 6 * scale;
        for (unsigned i = 0; i < height; i++)
            for (unsigned j = 0; j < width; j++)
            {
                unsigned bits = small[(unsigned char)*s][7 * i / height];
                bool ink = point ? j < 3 && i >= 23 && i < 26
                                 : (bits & (16 >> (j / scale))) != 0;
                if ((frame[(y + i) * FRAME_WIDTH + x + j] != 0) != ink)
                {
                    fprintf(stderr,
                            "Expected %s at row %u, mismatch at %u,%u\n", text,
                            y, x + j, y + i);
                    exit(EXIT_FAILURE);
                }
            }
        x += width;
    }
}

static void field(unsigned end, unsigned y, const char *text)
{
    // Include a leading space to catch an extra digit.
    expect(end + 1 - 6 * (strlen(text) + 1), y, 1, " ");
    expect(end + 1 - 6 * strlen(text), y, 1, text);
}

static void dashboard(void)
{
    struct readings r = {0};
    for (unsigned i = 0; i < 8; i++)
        counters[i] = UINT32_MAX - i;
    pins = (METER_SIGNATURE << 16) | 257;
    registers[3] = 483;
    telemetry_start();
    // The physical PERF bank order, independent of the renderer's enum.
    const uint32_t delta[] = {20000000, 10000000, 121, 17, 319, 564, 41, 923};
    for (unsigned i = 0; i < 8; i++)
        counters[i] += delta[i];
    now = IRQ_TIMER_HZ / 4 - 1;
    check(!telemetry_update(&r));
    now++;
    check(telemetry_update(&r));
    check(!memcmp(r.delta, delta, sizeof(delta)));
    check(r.busy_tenths == 660 && r.peak == 37 && r.resyncs == 4);
    check(r.pins == pins && r.net_frames == 483 && r.retransmits == 24);
    monitor_draw(frame, &r, CORE, false);
    expect(12, 44, 1, "IPC");
    expect(12, 56, 2, "0.500");
    expect(116, 56, 2, "2.000");
    field(138, 111, "121");
    field(222, 111, "17");
    field(307, 111, "319");
    field(138, 126, "564");
    field(222, 126, "41");
    field(307, 126, "923");
    monitor_draw(frame, &r, KERNEL, false);
    field(138, 98, "745");
    field(222, 98, "2");
    field(307, 98, "5120");
    field(138, 133, "8192");
    field(222, 133, "3072");
    field(307, 133, "5120");
    field(307, 164, "1024");
    monitor_draw(frame, &r, IO, false);
    field(138, 118, "11");
    field(307, 118, "13");
    field(138, 133, "21");
    field(222, 133, "22");
    field(307, 133, "23");
    field(138, 148, "31");

    r.game.frames = 10;
    r.game.play = (struct interval){.ticks = 250 * ms,
                                    .microjoules = 872000,
                                    .core_uj = 143000,
                                    .metered = true};
    monitor_draw(frame, &r, POWER, false);
    expect(12, 55, 3, "87.2 ");
    expect(67, 89, 1, "14.3 ");
    field(222, 162, "3.488");
    power_observe(&r.power, &(struct sensors){.internal = true,
                                              .input = true,
                                              .die_tenths = 321,
                                              .input_mv = 5100,
                                              .input_ma = 660});
    check(r.power.load.now == 3366);
    monitor_draw(frame, &r, RAILS, false);
    field(138, 125, "5.100");
    field(222, 125, "0.660");
    field(307, 125, "3.366");
    monitor_draw(frame, &r, SILICON, false);
    field(222, 124, "32.1");
    r.home = (struct interval){
        .ticks = 100 * ms, .microjoules = 234500, .metered = true};
    monitor_draw(frame, &r, PROFILE, false);
    field(307, 121, "2.345");
    field(307, 136, "3.488");
    field(307, 151, "--");

    // A missed revolution invalidates the window and takes a new baseline.
    now += UINT32_MAX - IRQ_TIMER_HZ;
    counters[0] = 900;
    check(!telemetry_update(&r));
    counters[0] += 103;
    now += IRQ_TIMER_HZ / 4;
    check(telemetry_update(&r) && r.delta[CYCLES] == 103 && !r.delta[RETIRED]);
}

// Whole-scale products per interval keep the expected energy exact.
static void advance(unsigned duration, unsigned input, unsigned core,
                    unsigned retired)
{
    now += duration * ms;
    meter_words[METER_COUNT] += duration * 10;
    meter_words[METER_BOARD_LO] += input << 24;
    meter_words[METER_CORE_LO] += core << 24;
    counters[1] += retired;
}

static void session(void)
{
    struct readings r = {0};
    memset(meter_words, 0, sizeof(meter_words));
    meter_words[METER_EPOCH] = 1;
    pins = METER_SIGNATURE << 16;
    telemetry_start();
    telemetry_wait();
    advance(100, 13, 2, 300);
    telemetry_wait_done(false);
    telemetry_play(false);
    advance(21, 7, 3, 501);
    telemetry_frame(true);
    telemetry_wait();
    advance(200, 23, 9, 800);
    telemetry_wait_done(true);
    telemetry_play(true);
    advance(32, 11, 5, 601);
    // Exercise the report above 32 bits with an oversized accumulator.
    meter_words[METER_BOARD_HI] = 8192;
    telemetry_frame(false);
    check(telemetry_update(&r));
    check(r.home.ticks == 100 * ms && r.home.microjoules == 13 * 2396);
    check(r.paused.ticks == 200 * ms && r.paused.microjoules == 23 * 2396);
    check(r.game.frames == 2 && r.game.retired == 1102);
    check(r.game.hangar.ticks == 21 * ms && r.game.hangar.core_uj == 1800);
    check(r.game.play.ticks == 53 * ms && r.game.play.samples == 530);

    // After quit, consume the report exactly once, even if polled twice.
    char line[256] = {0};
    int fd[2], saved = dup(STDOUT_FILENO);
    check(saved >= 0 && pipe(fd) == 0 && !fflush(stdout));
    check(dup2(fd[1], STDOUT_FILENO) >= 0);
    close(fd[1]);
    telemetry_report();
    telemetry_report();
    meter_words[METER_EPOCH] = 0;
    telemetry_play(false);
    telemetry_frame(false);
    telemetry_report();
    meter_words[METER_EPOCH] = 2;
    check(!fflush(stdout) && dup2(saved, STDOUT_FILENO) >= 0);
    close(saved);
    check(read(fd[0], line, sizeof(line) - 1) > 0);
    close(fd[0]);
    check(!strcmp(line, "TBT POWER frames=2 samples=0000000000000212 "
                        "ticks=0000000000349108 board_uj=000000012b80a878 "
                        "core_uj=00000000000012c0\n"));
    telemetry_play(false);
    advance(300, 19, 1, 97);
    telemetry_frame(false);
    check(telemetry_update(&r));
    check(r.delta[RETIRED] == 97 && r.game.retired == 97 && r.game.frames == 1);
    check(!r.paused.metered && !r.game.hangar.ticks);
}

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
    clocks(65000000);
    clocks(66600000);
    test_devices();
    conversion();
    accounting();
    dashboard();
    session();
    struct readings r = {0};
    r.delta[CYCLES] = 1;
    check(monitor_step(&r, POWER, true) == CORE);
    render(&r);
    struct boundary b = {0};
    run_begin(&r.game, b);
    b.tick = 30 * ms;
    run_frame(&r.game, &b, true);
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
        run_frame(&r.game, &b, true);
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
    s.input_ma = 450;
    power_observe(&r.power, &s);
    check(r.power.load.low == 2250 && r.power.load.high > 2250);
    check(r.power.die.low == r.power.die.high);
    render(&r);
    return 0;
}
