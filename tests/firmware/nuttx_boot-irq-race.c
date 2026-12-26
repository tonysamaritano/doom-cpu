#include <nuttx/irq.h>

#include "../../firmware/nuttx/boards/common/irq_timer.h"
#include "nuttx_test.h"

extern void delay_rx_update(unsigned offset);

static volatile unsigned deliveries;
static volatile bool saw_rx;

static int tx_ready(int irq, void *context, void *arg)
{
    CHECK(up_interrupt_context() && irq == IRQ_UART_TX_LINE);
    saw_rx = (timer_word(IRQ_TIMER_ENABLE) & IRQ_UART_RX) != 0;
    up_disable_irq(irq);
    ++deliveries;
    return 0;
}

void test_irq_race(void)
{
    CHECK(irq_attach(IRQ_UART_TX_LINE, tx_ready, NULL) == 0);
    CHECK(timer_word(IRQ_TIMER_ENABLE) == IRQ_TIMER);
    unsigned before[2] = {0}, after[2] = {0};
    // Enable RX, then disable it again at each of 1,024 offsets.
    for (unsigned trial = 0; trial < 2 * 1024; ++trial)
    {
        const bool enable = trial % 2 == 0;
        // The second byte holds TX ready low until the first finishes.
        // A stale read of ENABLE would bring TX back after its handler.
        up_putc('T');
        up_putc('X');
        up_enable_irq(IRQ_UART_TX_LINE);
        delay_rx_update(trial / 2);
        if (enable)
            up_enable_irq(IRQ_UART_RX_LINE);
        else
            up_disable_irq(IRQ_UART_RX_LINE);
        CHECK(up_irq_enable() == 1);
        while (deliveries == trial)
        {
        }
        CHECK(deliveries == trial + 1);
        CHECK(timer_word(IRQ_TIMER_ENABLE) ==
              (IRQ_TIMER | (enable ? IRQ_UART_RX : 0)));
        if (saw_rx == enable)
            ++after[enable];
        else
            ++before[enable];
    }
    for (unsigned i = 0; i < 2; ++i)
        CHECK(before[i] && after[i]);
    CHECK(irq_detach(IRQ_UART_TX_LINE) == 0);
}
