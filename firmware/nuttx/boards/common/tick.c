#include <assert.h>
#include <nuttx/arch.h>
#include <nuttx/clock.h>
#include <nuttx/irq.h>

#include "irq_timer.h"
#include "timer_scale.h"

#define TICK_UNITS ((uint64_t)IRQ_TIMER_HZ * CONFIG_USEC_PER_TICK)
_Static_assert(TICK_UNITS >= USEC_PER_SEC, "tick shorter than one timer count");

static uint64_t deadline;
static uint32_t remainder;

#ifdef CONFIG_SCHED_CPULOAD_EXTCLK
// The existing free-running counter supplies the external load clock.
// No extra interrupt. Each timer IRQ bounds the unsigned delta to far less
// than one wrap, including across the low word rolling over.
_Static_assert(CONFIG_SCHED_CPULOAD_TICKSPERSEC > 0 &&
                   CONFIG_SCHED_CPULOAD_TICKSPERSEC <= IRQ_TIMER_HZ,
               "Load clock must fit the board timer");
#define LOAD_WINDOW                                                            \
    (CONFIG_SCHED_CPULOAD_TICKSPERSEC * 1ULL *                                 \
     CONFIG_SCHED_CPULOAD_TIMECONSTANT)
_Static_assert(LOAD_WINDOW * 1000 <= UINT32_MAX, "procfs scales load by 1000");
static uint32_t load_base, load_fraction;

uint32_t rd32_elapsed_load_ticks(void)
{
    return rd32_load_delta(timer_word(IRQ_TIMER_COUNT_LO), &load_base,
                           &load_fraction, IRQ_TIMER_HZ,
                           CONFIG_SCHED_CPULOAD_TICKSPERSEC);
}
#endif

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
#ifdef CONFIG_SCHED_CPULOAD_EXTCLK
    load_base = (uint32_t)deadline;
    load_fraction = 0;
#endif
    remainder = 0;
    advance();
    arm();
    up_enable_irq(IRQ_TIMER_LINE);
    up_irq_restore(flags);
}
