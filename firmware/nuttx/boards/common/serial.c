#include <errno.h>
#include <limits.h>
#include <nuttx/arch.h>
#include <nuttx/irq.h>
#include <nuttx/mutex.h>
#include <nuttx/serial/serial.h>
#include <rd32_soc.h>
#include <sys/ioctl.h>
#include <termios.h>

#include "serial.h"

static volatile uint8_t *const uart = (volatile uint8_t *)(uintptr_t)UART0_BASE;
static struct serial_icounter_s errors;

// One serial dispatch per trap on this single core. Both directions
// share the allowance. Registration and task-context I/O run outside it.
enum
{
    SERVICE_BYTES = 32,
    CHECK_TIMER_EVERY = 4
};
static unsigned remaining = UINT_MAX;

static bool ready(uint8_t mask)
{
    if (!remaining)
    {
        // One refusal ends the upper-half loop. A wakeup callback may
        // then poll TX in the same trap and must be able to make progress.
        remaining = UINT_MAX;
        return false;
    }
    return (uart[IRQ_UART_STATUS] & mask) != 0;
}

static void transferred(void)
{
    if (remaining == UINT_MAX)
        return;
    --remaining;
    // Leave time to wake a blocked task and restore its context before
    // the pending tick can run. A masked tick must not stall the UART.
    if (remaining % CHECK_TIMER_EVERY == 0 &&
        rd32_pending_irq() == IRQ_TIMER_LINE)
        remaining = 0;
}

static void collect_errors(void)
{
    uint8_t flags =
        uart[IRQ_UART_STATUS] & (IRQ_UART_OVERRUN | IRQ_UART_FRAMING);
    if (flags)
    {
        uart[IRQ_UART_STATUS] = flags;
        if (flags & IRQ_UART_OVERRUN)
            ++errors.overrun;
        if (flags & IRQ_UART_FRAMING)
            ++errors.frame;
    }
}

static int serial_ioctl(struct file *file, int cmd, unsigned long arg)
{
    // The upper half adds the software flags and VMIN/VTIME. It forwards
    // TCSETS only when the requested wire settings differ from TCGETS.
    if (cmd == TCGETS)
    {
        struct termios *settings = (struct termios *)arg;
        if (!settings)
            return -EINVAL;
        *settings = (struct termios){.c_cflag = CS8 | CREAD | CLOCAL};
        return cfsetspeed(settings, IRQ_TIMER_HZ / IRQ_UART_CLKS_PER_BIT);
    }
    if (cmd == TCSETS)
        return -EINVAL;
    if (cmd != TIOCGICOUNT)
        return -ENOTTY;
    if (!arg)
        return -EINVAL;
    irqstate_t flags = up_irq_save();
    collect_errors();
    *(struct serial_icounter_s *)arg = errors;
    up_irq_restore(flags);
    return 0;
}

static void rxint(uart_dev_t *dev, bool enable)
{
    if (enable)
    {
        up_enable_irq(IRQ_UART_RX_LINE);
        up_enable_irq(IRQ_UART_ERROR_LINE);
    }
    else
    {
        up_disable_irq(IRQ_UART_RX_LINE);
        up_disable_irq(IRQ_UART_ERROR_LINE);
    }
}

static bool rxavailable(uart_dev_t *dev)
{
    return ready(IRQ_UART_RX_VALID);
}

static int receive_byte(uart_dev_t *dev, unsigned *status)
{
    // uart_recvchars consumes even when the upper ring will discard this
    // byte. The hardware's sticky faults are independent of individual bytes.
    const struct uart_buffer_s *ring = &dev->recv;
    int next = ring->head + 1;
    if ((next == ring->size ? 0 : next) == ring->tail)
        ++errors.buf_overrun;
    *status = 0;
    int byte = uart[0];
    transferred();
    return byte;
}

static void txint(uart_dev_t *dev, bool enable)
{
    if (enable)
        up_enable_irq(IRQ_UART_TX_LINE);
    else
        up_disable_irq(IRQ_UART_TX_LINE);
}

static bool txready(uart_dev_t *dev)
{
    return ready(IRQ_UART_TX_READY);
}

static void send_byte(uart_dev_t *dev, int ch)
{
    uart[0] = (uint8_t)ch;
    transferred();
}

static bool txempty(uart_dev_t *dev)
{
    return (uart[IRQ_UART_STATUS] & IRQ_UART_TX_IDLE) != 0;
}

static int serial_interrupt(int irq, void *context, void *arg)
{
    remaining = SERVICE_BYTES;
    if (irq == IRQ_UART_RX_LINE)
        uart_recvchars(arg);
    else if (irq == IRQ_UART_TX_LINE)
        uart_xmitchars(arg);
    else
        collect_errors();
    remaining = UINT_MAX;
    return 0;
}

static const int lines[] = {IRQ_UART_RX_LINE, IRQ_UART_TX_LINE,
                            IRQ_UART_ERROR_LINE};

static void shutdown_uart(uart_dev_t *dev)
{
    rxint(dev, false);
    txint(dev, false);
}

static int setup(uart_dev_t *dev)
{
    shutdown_uart(dev);
    // Keep input that arrived after the ROM acknowledged the jump.
    collect_errors();
    return 0;
}

static int attach(uart_dev_t *dev)
{
    for (unsigned i = 0; i < sizeof(lines) / sizeof(lines[0]); ++i)
    {
        int result = irq_attach(lines[i], serial_interrupt, dev);
        if (result < 0)
        {
            while (i)
                irq_detach(lines[--i]);
            return result;
        }
    }
    return 0;
}

static void detach(uart_dev_t *dev)
{
    shutdown_uart(dev);
    for (unsigned i = 0; i < sizeof(lines) / sizeof(lines[0]); ++i)
        irq_detach(lines[i]);
}

static const struct uart_ops_s operations = {
    .setup = setup,
    .shutdown = shutdown_uart,
    .attach = attach,
    .detach = detach,
    .ioctl = serial_ioctl,
    .receive = receive_byte,
    .rxint = rxint,
    .rxavailable = rxavailable,
    .send = send_byte,
    .txint = txint,
    .txready = txready,
    .txempty = txempty,
};

static char rx[256], tx[256];
static uart_dev_t console = {
    .isconsole = true,
    .recv = {.size = sizeof(rx), .buffer = rx},
    .xmit = {.size = sizeof(tx), .buffer = tx},
    .ops = &operations,
};

void rd32_serial_capture(void)
{
    // Sole owner until registration. Seed the empty ring without calling
    // the upper half before its locks exist. Keep one slot free.
    unsigned count = 0;
    while (count < sizeof(rx) - 1 && rxavailable(&console))
        rx[count++] = uart[0];
    console.recv.head = count;
}

int rd32_serial_register(void)
{
    // NuttX skips setup on first open for a console.
    setup(&console);
    int result = uart_register("/dev/console", &console);
    // The ring and semaphores are ready, but idle stdio has not opened
    // the device yet. Drain the handoff burst before that work fills RX.
    if (result == 0 && rxavailable(&console))
        uart_recvchars(&console);
    return result;
}

#ifdef CONFIG_SIG_DEFAULT
// A terminating signal can interrupt uart_writev with the TX ring locked,
// including while the writer sleeps on a full ring. Resume any pending
// transfer and release only locks owned by the exiting task.
void __real__exit(int status) __attribute__((noreturn));

void __wrap__exit(int status)
{
    if (nxmutex_is_hold(&console.xmit.lock))
    {
        if (console.xmit.head != console.xmit.tail)
            txint(&console, true);
        nxmutex_unlock(&console.xmit.lock);
    }
    // A reader can hold RX while echo waits for the transmitter.
    if (nxmutex_is_hold(&console.recv.lock))
        nxmutex_unlock(&console.recv.lock);
    __real__exit(status);
}
#endif
