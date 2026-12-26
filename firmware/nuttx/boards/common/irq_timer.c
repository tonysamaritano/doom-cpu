#include <nuttx/arch.h>
#include <nuttx/clock.h>
#include <rd32_soc.h>

static uint32_t timer_word(uintptr_t offset)
{
    return *(volatile const uint32_t *)(IRQ_TIMER_BASE + offset);
}

static uint64_t timer_ticks(void)
{
    uint32_t high, low;
    do
    {
        high = timer_word(IRQ_TIMER_COUNT_HI);
        low = timer_word(IRQ_TIMER_COUNT_LO);
    } while (high != timer_word(IRQ_TIMER_COUNT_HI));
    return ((uint64_t)high << 32) | low;
}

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
