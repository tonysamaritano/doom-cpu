#include <assert.h>
#include <nuttx/arch.h>
#include <nuttx/clock.h>
#include <nuttx/irq.h>

#include "irq_timer.h"

#define TICK_UNITS ((uint64_t)IRQ_TIMER_HZ * CONFIG_USEC_PER_TICK)
_Static_assert(TICK_UNITS >= USEC_PER_SEC, "tick shorter than one timer count");

static uint64_t deadline;
static uint32_t remainder;

static void advance(void)
{
    deadline += TICK_UNITS / USEC_PER_SEC;
    remainder += TICK_UNITS % USEC_PER_SEC;
    if (remainder >= USEC_PER_SEC)
    {
        remainder -= USEC_PER_SEC;
        ++deadline;
    }
}

static void arm(void)
{
    // The high word commits both halves together.
    timer_write(IRQ_TIMER_COMPARE_LO, (uint32_t)deadline);
    timer_write(IRQ_TIMER_COMPARE_HI, (uint32_t)(deadline >> 32));
}

static int tick(int irq, void *context, void *arg)
{
    // Bound catch-up at entry. Another expiration while processing ticks
    // will reassert the level when the new deadline is committed.
    const uint64_t now = timer_ticks();
    while (deadline <= now)
    {
        advance();
        nxsched_process_timer();
    }
    arm();
    return 0;
}

void up_timer_initialize(void)
{
    irqstate_t flags = up_irq_save();
    up_disable_irq(IRQ_TIMER_LINE);
    VERIFY(irq_attach(IRQ_TIMER_LINE, tick, NULL));
    deadline = timer_ticks();
    remainder = 0;
    advance();
    arm();
    up_enable_irq(IRQ_TIMER_LINE);
    up_irq_restore(flags);
}
