#include <nuttx/clock.h>
#include <nuttx/irq.h>
#include <unistd.h>

#include "../../firmware/nuttx/boards/common/buttons.h"
#include "../../firmware/nuttx/boards/common/irq_timer.h"
#include "nuttx_test.h"

enum
{
    PERIOD = IRQ_TIMER_HZ / TICK_PER_SEC,
    GAP = (PERIOD + 1) / 2,
    BURST = 4
};
_Static_assert(IRQ_TIMER_HZ % TICK_PER_SEC == 0, "fixture needs integer ticks");

/* Observe what the real hook supplies without replacing the filter. */
static volatile struct button_sample samples[32];
static volatile unsigned count, depth;

extern void __real_button_stream_sample(struct button_stream *, uint16_t,
                                        uint64_t, uint64_t);

void __wrap_button_stream_sample(struct button_stream *s, uint16_t raw,
                                 uint64_t at, uint64_t gap)
{
    CHECK(up_interrupt_context() && gap == GAP);
    CHECK(at <= timer_ticks() && count < sizeof(samples) / sizeof(samples[0]));
    samples[count] = (struct button_sample){at, raw};
    ++count;
    __real_button_stream_sample(s, raw, at, gap);
    depth = s->depth;
}

static void expect_change(unsigned first, uint16_t mask)
{
    struct button_sample sample;
    CHECK(rd32_buttons_take(&sample) == BUTTON_CHANGE);
    CHECK(first < count && samples[first].held == mask);
    unsigned i = first + 1;
    while (i < count && samples[i].at - samples[first].at < GAP)
        ++i;
    CHECK(i < count && sample.at == samples[i].at && sample.held == mask);
    CHECK(rd32_buttons_take(&sample) == BUTTON_EMPTY);
}

void test_controls(void)
{
    CHECK(up_irq_save() == 1);
    expect_change(0, 256);
    uint64_t before = timer_ticks();
    struct button_sample start = rd32_buttons_flush();
    CHECK(start.held == 256 && before <= start.at && start.at <= timer_ticks());
    CHECK(up_irq_save() == 0);

    /* Change the controls while ticks are masked. The delayed hook calls
     * all see the new levels, but cannot yet qualify them. */
    unsigned first = count;
    up_puts("Pins\n");
    up_udelay(BURST * USEC_PER_TICK);
    CHECK(count == first);
    uint64_t released = timer_ticks();
    up_irq_restore(1);
    while (count < first + BURST)
        CHECK(timer_ticks() - released < GAP);
    CHECK(samples[first].at >= released);
    CHECK(samples[first + BURST - 1].at - samples[first].at < GAP);
    for (unsigned i = first; i < first + BURST; ++i)
        CHECK(samples[i].held == 5);
    struct button_sample sample;
    CHECK(rd32_buttons_take(&sample) == BUTTON_EMPTY);
    CHECK(usleep(3 * USEC_PER_TICK) == 0);
    expect_change(first, 5);

    first = count;
    up_puts("Down\n");
    CHECK(usleep(4 * USEC_PER_TICK) == 0);
    while (first < count && samples[first].held == 5)
        ++first;
    expect_change(first, 0);

    /* Leave a confirmed change for the epoch flush. Returning the held
     * state alone would replay this press in the next epoch. */
    up_puts("Flush\n");
    CHECK(usleep(4 * USEC_PER_TICK) == 0);
    CHECK(depth == 1 && samples[count - 1].held == 128);
    before = timer_ticks();
    start = rd32_buttons_flush();
    CHECK(start.held == 128 && before <= start.at && start.at <= timer_ticks());
    CHECK(rd32_buttons_take(&sample) == BUTTON_EMPTY);
    struct button_stats stats = rd32_buttons_stats();
    CHECK(stats.peak == 1 && !stats.resyncs);
    CHECK(up_irq_save() == 1);
    up_irq_restore(1);
    up_puts("Buttons verified");
}
