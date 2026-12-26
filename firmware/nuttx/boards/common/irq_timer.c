#include <nuttx/arch.h>
#include <nuttx/clock.h>

#include "irq_timer.h"

void up_udelay(useconds_t microseconds)
{
    if (microseconds == 0)
        return;

    // Count from the first sample, including time spent servicing interrupts.
    const uint64_t start = timer_ticks();
#if IRQ_TIMER_HZ % USEC_PER_SEC == 0
    const uint64_t ticks =
        (uint64_t)microseconds * (IRQ_TIMER_HZ / USEC_PER_SEC);
#else
    const uint64_t ticks =
        ((uint64_t)microseconds * IRQ_TIMER_HZ + USEC_PER_SEC - 1) /
        USEC_PER_SEC;
#endif
    while (timer_ticks() - start < ticks)
    {
    }
}
