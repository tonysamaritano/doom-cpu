#include <errno.h>
#include <fcntl.h>
#include <nuttx/fs/fs.h>
#include <nuttx/irq.h>
#include <nuttx/serial/serial.h>
#include <termios.h>
#include <unistd.h>

#include "../../firmware/nuttx/boards/common/irq_timer.h"
#include "../../firmware/nuttx/boards/common/serial.h"
#include "nuttx_test.h"
#include "nuttx_timing.h"

static uart_dev_t *console;
static const unsigned lines = IRQ_UART_RX | IRQ_UART_TX | IRQ_UART_ERROR;
static unsigned attached;
static int fail_line = -1;

int __real_irq_attach(int irq, xcpt_t isr, void *arg);
int __real_uart_register(const char *path, uart_dev_t *dev);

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

int main(int argc, char **argv)
{
    CHECK(attached == lines);
    CHECK(write(STDOUT_FILENO, "?", 1) == 1);
    char input[2];
    CHECK(read(STDIN_FILENO, input, sizeof(input)) == 2);
    CHECK(input[0] == 'g' && input[1] == '\n');
    CHECK(tcdrain(STDOUT_FILENO) == 0);
    struct termios attributes = {0};
    CHECK(tcgetattr(STDOUT_FILENO, &attributes) == 0);
    attributes.c_oflag &= ~OPOST;
    CHECK(tcsetattr(STDOUT_FILENO, TCSANOW, &attributes) == 0);

    const uint32_t sent = UINT32_MAX - IRQ_UART_CLKS_PER_BIT;
    const uint32_t end = sent + 20 * IRQ_UART_CLKS_PER_BIT;
    CHECK(!rd32_tx_elapsed(sent, end - 1));
    CHECK(rd32_tx_elapsed(sent, end));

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
    up_irq_restore(flags);

    CHECK(write(STDOUT_FILENO, "DE\n", 3) == 3);
    CHECK(tcdrain(STDOUT_FILENO) == 0);
    MARK(drained);
    CHECK(write(STDOUT_FILENO, "OK\n", 3) == 3);
    for (;;)
    {
    }
}
