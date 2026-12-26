#include <errno.h>
#include <fcntl.h>
#include <nuttx/arch.h>
#include <nuttx/fs/fs.h>
#include <nuttx/irq.h>
#include <nuttx/serial/serial.h>
#include <sched.h>
#include <termios.h>
#include <unistd.h>

#include "../../firmware/nuttx/boards/common/irq_timer.h"
#include "nuttx_test.h"
#include "nuttx_timing.h"

static uart_dev_t *console;
static const unsigned lines = IRQ_UART_RX | IRQ_UART_TX | IRQ_UART_ERROR;
static unsigned attached;
static int fail_line = -1;
static volatile bool report_from_irq;

int __real_irq_attach(int irq, xcpt_t isr, void *arg);
int __real_uart_register(const char *path, uart_dev_t *dev);
void __real_uart_datareceived(uart_dev_t *dev);

void __wrap_uart_datareceived(uart_dev_t *dev)
{
    if (report_from_irq)
    {
        CHECK(up_interrupt_context());
        CHECK(write(STDOUT_FILENO, "IRQ\n", 4) == 4);
        report_from_irq = false;
    }
    __real_uart_datareceived(dev);
}

int __wrap_irq_attach(int irq, xcpt_t isr, void *arg)
{
    unsigned bit = 1u << irq;
    if (!(lines & bit))
        return __real_irq_attach(irq, isr, arg);
    CHECK(!(timer_word(IRQ_TIMER_ENABLE) & lines));
    CHECK(isr ? !(attached & bit) : (attached & bit));
    if (isr && irq == fail_line)
        return -EIO;
    int result = __real_irq_attach(irq, isr, arg);
    if (result == 0)
        attached ^= bit;
    return result;
}

int __wrap_uart_register(const char *path, uart_dev_t *dev)
{
    console = dev;
    CHECK(__real_uart_register(path, dev) == 0);

    // Idle will hold its console open indefinitely. Exercise real first
    // opens and last closes before it takes that reference.
    struct file file;
    const int flags = O_RDWR | O_NONBLOCK;
    const int failures[] = {IRQ_UART_RX_LINE, IRQ_UART_TX_LINE,
                            IRQ_UART_ERROR_LINE};
    for (unsigned i = 0; i < sizeof(failures) / sizeof(failures[0]); ++i)
    {
        fail_line = failures[i];
        CHECK(file_open(&file, path, flags) == -EIO);
        CHECK(!dev->open_count && !attached);
        CHECK(!(timer_word(IRQ_TIMER_ENABLE) & lines));
        fail_line = -1;
        CHECK(file_open(&file, path, flags) == 0);
        CHECK(dev->open_count == 1 && attached == lines);
        CHECK((timer_word(IRQ_TIMER_ENABLE) & lines) ==
              (IRQ_UART_RX | IRQ_UART_ERROR));
        CHECK(file_close(&file) == 0);
        CHECK(!dev->open_count && !attached);
        CHECK(!(timer_word(IRQ_TIMER_ENABLE) & lines));
    }
    return 0;
}

static int prompt(int argc, char **argv)
{
    CHECK(write(STDOUT_FILENO, "batch", 5) == 5);
    return 0;
}

static void test_termios(void)
{
    struct termios settings = {0};
    CHECK(tcgetattr(STDIN_FILENO, &settings) == 0);
    CHECK(settings.c_cc[VMIN] == 1 && settings.c_cc[VTIME] == 0);
    CHECK(cfgetspeed(&settings) == IRQ_TIMER_HZ / IRQ_UART_CLKS_PER_BIT);
    CHECK((settings.c_cflag & (CSIZE | PARENB | CSTOPB | CRTSCTS)) == CS8);

    cfmakeraw(&settings);
    settings.c_cc[VMIN] = 64;
    settings.c_cc[VTIME] = 2;
    CHECK(tcsetattr(STDIN_FILENO, TCSANOW, &settings) == 0);
    struct termios actual = {0};
    CHECK(tcgetattr(STDIN_FILENO, &actual) == 0);
    CHECK(actual.c_cc[VMIN] == 64 && actual.c_cc[VTIME] == 2);
    CHECK(!(actual.c_lflag & (ICANON | ECHO)));

    // Reject hardware changes before applying any software fields.
    actual.c_cc[VMIN] = 1;
    actual.c_cflag |= PARENB;
    CHECK(tcsetattr(STDIN_FILENO, TCSANOW, &actual) < 0 && errno == EINVAL);
    actual.c_cflag &= ~PARENB;
    CHECK(cfsetspeed(&actual, B9600) == 0);
    CHECK(tcsetattr(STDIN_FILENO, TCSANOW, &actual) < 0 && errno == EINVAL);
    CHECK(tcgetattr(STDIN_FILENO, &actual) == 0);
    CHECK(actual.c_cc[VMIN] == 64 &&
          cfgetspeed(&actual) == cfgetspeed(&settings));

    settings.c_cc[VTIME] = 0;
    CHECK(tcsetattr(STDIN_FILENO, TCSANOW, &settings) == 0);
    // Only send the prompt once this reader blocks on an empty ring.
    // Otherwise the upper half can legitimately return a short read.
    CHECK(task_create("prompt", CONFIG_INIT_PRIORITY - 1, 2048, prompt, NULL) >
          0);
    unsigned char data[64];
    CHECK(read(STDIN_FILENO, data, sizeof(data)) == sizeof(data));
    for (unsigned i = 0; i < sizeof(data); ++i)
        CHECK(data[i] == i);
}

int main(int argc, char **argv)
{
    CHECK(attached == lines);
    CHECK(write(STDOUT_FILENO, "?", 1) == 1);
    char input[2];
    CHECK(read(STDIN_FILENO, input, sizeof(input)) == 2);
    CHECK(input[0] == 'g' && input[1] == '\n');
    CHECK(tcdrain(STDOUT_FILENO) == 0);
    test_termios();

    // Poll the actual predicate without a scheduler sleep hiding a short
    // drain. Like the upper half, issue the stores with interrupts masked.
    irqstate_t flags = up_irq_save();
    CHECK(uart_txready(console));
    uart_send(console, 'A');
    while (!uart_txempty(console))
    {
    }
    MARK(empty_one);
    uart_send(console, 'B');
    while (!uart_txready(console))
    {
    }
    uart_send(console, 'C');
    while (!uart_txempty(console))
    {
    }
    MARK(empty_pair);
    // Preload DATA directly to fit within one character time even on
    // cold caches. The driver's final write must clear ready.
    volatile uint8_t *const data = (volatile uint8_t *)(uintptr_t)UART0_BASE;
    for (unsigned i = 0; i < IRQ_UART_TX_DEPTH; ++i)
        *data = '!' + i;
    CHECK(uart_txready(console));
    uart_send(console, '!' + IRQ_UART_TX_DEPTH);
    CHECK(!uart_txready(console));
    while (!uart_txempty(console))
    {
    }
    MARK(empty_full);
    up_irq_restore(flags);

    CHECK(write(STDOUT_FILENO, "DE\n", 3) == 3);
    CHECK(tcdrain(STDOUT_FILENO) == 0);
    MARK(drained);

    // Leave more than a FIFO of output to send. The pin observer checks
    // that a TX interrupt actually refills it while tcdrain is waiting.
    unsigned char burst[2 * IRQ_UART_TX_DEPTH + 1];
    for (unsigned i = 0; i < sizeof(burst) - 1; ++i)
        burst[i] = '!' + i;
    burst[sizeof(burst) - 1] = '\n';
    CHECK(write(STDOUT_FILENO, burst, sizeof(burst)) == sizeof(burst));
    CHECK(tcdrain(STDOUT_FILENO) == 0);
    MARK(drained_refill);

    // Release one full service batch. The callback above uses the
    // interrupt-context polled write path after RX spends the allowance.
    unsigned char pending[32];
    struct termios settings = {0};
    CHECK(tcgetattr(STDIN_FILENO, &settings) == 0);
    settings.c_cc[VMIN] = sizeof(pending);
    CHECK(tcsetattr(STDIN_FILENO, TCSANOW, &settings) == 0);
    up_disable_irq(IRQ_UART_RX_LINE);
    report_from_irq = true;
    CHECK(write(STDOUT_FILENO, "held", 4) == 4);
    up_udelay(800);
    up_enable_irq(IRQ_UART_RX_LINE);
    CHECK(read(STDIN_FILENO, pending, sizeof(pending)) == sizeof(pending));
    CHECK(!report_from_irq);
    for (unsigned i = 0; i < sizeof(pending); ++i)
        CHECK(pending[i] == i);
    CHECK(write(STDOUT_FILENO, "OK\n", 3) == 3);
    for (;;)
    {
    }
}
