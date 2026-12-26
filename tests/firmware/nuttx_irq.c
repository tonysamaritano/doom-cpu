#include <nuttx/arch.h>
#include <nuttx/irq.h>
#include <rd32_soc.h>

#include "nuttx_test.h"

static volatile unsigned deliveries;

static volatile uint32_t *const enabled =
    (volatile uint32_t *)(IRQ_TIMER_BASE + IRQ_TIMER_ENABLE);

// The timer and TX are both level-sensitive. Mask one per trap and let
// the remaining enabled level interrupt again on return.
uintreg_t *__wrap_rd32_dispatch(uintreg_t *frame, uintreg_t cause,
                                uintreg_t value)
{
    CHECK(cause == 0x8000000b && value == 0);
    CHECK(frame[REG_IE] == 1 && up_irq_save() == 0);
    CHECK(deliveries < 2);
    int irq = rd32_pending_irq();
    CHECK(irq == (deliveries == 0 ? IRQ_TIMER_LINE : IRQ_UART_TX_LINE));
    up_disable_irq(irq);
    CHECK(up_irq_save() == 0);
    ++deliveries;
    return frame;
}

void __wrap_nx_start(void)
{
    // Inherit an expired deadline and an armed source with global IRQs off.
    *(volatile uint32_t *)(IRQ_TIMER_BASE + IRQ_TIMER_COMPARE_LO) = 0;
    *(volatile uint32_t *)(IRQ_TIMER_BASE + IRQ_TIMER_COMPARE_HI) = 0;
    *enabled = IRQ_TIMER;
    up_irqinitialize();
    CHECK(up_irq_save() == 1);
    CHECK(*enabled == 0 && deliveries == 0 && rd32_pending_irq() < 0);

    // The controller must preserve the global state and unrelated sources.
    up_irq_enable();
    up_enable_irq(IRQ_UART_RX_LINE);
    up_enable_irq(IRQ_UART_ERROR_LINE);
    up_enable_irq(-1);
    up_enable_irq(32);
    up_disable_irq(33);
    CHECK(up_irq_save() == 1);
    CHECK(*enabled == (IRQ_UART_RX | IRQ_UART_ERROR));
    CHECK(rd32_pending_irq() < 0);
    up_enable_irq(IRQ_UART_TX_LINE);
    CHECK(rd32_pending_irq() == IRQ_UART_TX_LINE);
    up_enable_irq(IRQ_TIMER_LINE);
    CHECK(rd32_pending_irq() == IRQ_TIMER_LINE);
    CHECK(up_irq_save() == 0 && deliveries == 0);
    up_irq_enable();
    CHECK(deliveries == 2 && up_irq_save() == 1);
    CHECK(*enabled == (IRQ_UART_RX | IRQ_UART_ERROR));
    CHECK(rd32_pending_irq() < 0);
    up_puts("OK\n");
    for (;;)
    {
    }
}
