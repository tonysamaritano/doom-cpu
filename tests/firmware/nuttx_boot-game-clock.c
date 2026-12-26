#include <unistd.h>

#include "../../firmware/examples/doomgeneric/tic_clock.h"
#include "../../firmware/nuttx/boards/common/irq_timer.h"
#include "nuttx_test.h"

enum
{
    TICS = 35
};

static uint64_t cutoff(uint64_t epoch, unsigned tic)
{
    return epoch + ((uint64_t)tic * IRQ_TIMER_HZ + TICS - 1) / TICS;
}

static void boundaries(uint64_t epoch)
{
    struct tic_clock clock = tic_clock_start(epoch, IRQ_TIMER_HZ, TICS);
    CHECK(!tic_clock_take(&clock, epoch));
    for (unsigned i = 1; i <= 4096; ++i)
    {
        uint64_t due = cutoff(epoch, i);
        CHECK(!tic_clock_take(&clock, due - 1));
        CHECK(tic_clock_take(&clock, due));
        CHECK(clock.deadline == due);
        CHECK(!tic_clock_take(&clock, due + 1));
    }
}

static unsigned catch_up(struct tic_clock *clock, uint64_t epoch, uint64_t now,
                         unsigned previous)
{
    unsigned expected = (now - epoch) * TICS / IRQ_TIMER_HZ;
    while (previous < expected)
    {
        CHECK(tic_clock_take(clock, now));
        ++previous;
        CHECK(clock->deadline == cutoff(epoch, previous));
    }
    CHECK(!tic_clock_take(clock, now));
    return previous;
}

void test_game_clock(void)
{
    boundaries(UINT32_MAX - 99u);
    boundaries(UINT64_MAX - 99u);

    // Variable rendering delays must leave the same tic and input cutoffs.
    uint64_t epoch = UINT64_MAX - IRQ_TIMER_HZ / 2;
    struct tic_clock clock = tic_clock_start(epoch, IRQ_TIMER_HZ, TICS);
    unsigned taken = 0;
    for (unsigned i = 1; i <= 100; ++i)
        taken = catch_up(&clock, epoch, cutoff(epoch, i * i / 10) + i, taken);
    CHECK(taken == 1000);

    // Let several real deadlines pass while the NuttX task is asleep.
    epoch = timer_ticks();
    clock = tic_clock_start(epoch, IRQ_TIMER_HZ, TICS);
    CHECK(usleep(110000) == 0);
    CHECK(catch_up(&clock, epoch, timer_ticks(), 0) >= 3);
    up_puts("Game clock verified");
}
