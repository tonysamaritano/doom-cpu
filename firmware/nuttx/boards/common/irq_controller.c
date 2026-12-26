#include <nuttx/arch.h>
#include <nuttx/irq.h>

#include "irq_timer.h"

_Static_assert(NR_IRQS <= 32, "IRQ enable must fit in one word");

void up_irqinitialize(void)
{
    up_irq_save();
    timer_write(IRQ_TIMER_ENABLE, 0);
    rd32_install_trap_vector();
#ifndef CONFIG_SUPPRESS_INTERRUPTS
    up_irq_enable();
#endif
}

static void set_irq(int irq, bool enable)
{
    if ((unsigned)irq >= NR_IRQS)
        return;

    const uint32_t bit = 1u << irq;
    irqstate_t flags = up_irq_save();
    uint32_t mask = timer_word(IRQ_TIMER_ENABLE);
    timer_write(IRQ_TIMER_ENABLE, enable ? mask | bit : mask & ~bit);
    up_irq_restore(flags);
}

void up_enable_irq(int irq)
{
    set_irq(irq, true);
}

void up_disable_irq(int irq)
{
    set_irq(irq, false);
}

int rd32_pending_irq(void)
{
    // Pending includes masked levels. Service the lowest enabled line first.
    // Any remaining level will trigger again on return from the trap.
    uint32_t pending = timer_word(IRQ_TIMER_PENDING);
    pending &= timer_word(IRQ_TIMER_ENABLE);
    return pending ? __builtin_ctz(pending) : -1;
}
