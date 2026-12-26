#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <nuttx/serial/serial.h>
#include <rd32_soc.h>
#include <sched.h>
#include <semaphore.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

#include "nuttx_test.h"
#include "nuttx_timing.h"

static void check_errors(unsigned frames, unsigned overruns)
{
    // TIOCGICOUNT also polls and clears both flags. Require the actual IRQ
    // handler to have acknowledged them before the task can do that.
    volatile const uint8_t *uart = (volatile const uint8_t *)UART0_BASE;
    CHECK(!(uart[IRQ_UART_STATUS] & (IRQ_UART_FRAMING | IRQ_UART_OVERRUN)));
    struct serial_icounter_s errors;
    CHECK(ioctl(STDIN_FILENO, TIOCGICOUNT, (unsigned long)&errors) == 0);
    CHECK(errors.frame == frames && errors.overrun == overruns);
    CHECK(!errors.buf_overrun && !errors.parity && !errors.brk);
}

static void read_next(unsigned char expected)
{
    unsigned char byte;
    CHECK(write(STDOUT_FILENO, "next", 4) == 4);
    CHECK(read(STDIN_FILENO, &byte, 1) == 1 && byte == expected);
}

static sem_t done;

static int reader(int argc, char **argv)
{
    unsigned char byte;
    MARK(reader_wait);
    CHECK(read(STDIN_FILENO, &byte, 1) == 1 && byte == 0x7e);
    MARK(reader_done);
    CHECK(sem_post(&done) == 0);
    return 0;
}

static void check_waiting(pid_t pid)
{
    irqstate_t flags = up_irq_save();
    struct tcb_s *task = nxsched_get_tcb(pid);
    bool waiting = task && task->task_state == TSTATE_WAIT_SEM;
    up_irq_restore(flags);
    CHECK(waiting);
}

static void check_blocked_reader(void)
{
    // Calling read after the fault can reenable RX and hide a broken IRQ
    // handler. Start one higher-priority read before sending either byte.
    CHECK(sem_init(&done, 0, 0) == 0);
    pid_t pid =
        task_create("reader", CONFIG_INIT_PRIORITY + 1, 2048, reader, NULL);
    CHECK(pid > 0);
    check_waiting(pid);
    CHECK(write(STDOUT_FILENO, "wait", 4) == 4);
    CHECK(usleep(10000) == 0);
    check_waiting(pid);
    check_errors(2, 1);
    CHECK(write(STDOUT_FILENO, "wake", 4) == 4);
    CHECK(sem_wait(&done) == 0);
    CHECK(sem_destroy(&done) == 0);
    check_errors(2, 1);
}

int main(int argc, char **argv)
{
    struct termios settings = {0};
    CHECK(tcgetattr(STDIN_FILENO, &settings) == 0);
    cfmakeraw(&settings);
    settings.c_cc[VMIN] = 1;
    settings.c_cc[VTIME] = 0;
    CHECK(tcsetattr(STDIN_FILENO, TCSANOW, &settings) == 0);
    check_errors(0, 0);

    CHECK(write(STDOUT_FILENO, "frame", 5) == 5);
    CHECK(usleep(10000) == 0);
    check_errors(1, 0);
    read_next(0xa5);

    // Hold only RX service. The error line and scheduler tick stay live
    // while the host sends one more character than the hardware can hold.
    up_disable_irq(IRQ_UART_RX_LINE);
    CHECK(write(STDOUT_FILENO, "fill", 4) == 4);
    CHECK(usleep(10000) == 0);
    check_errors(1, 1);
    MARK(fifo_release);
    up_enable_irq(IRQ_UART_RX_LINE);

    unsigned char bytes[IRQ_UART_RX_DEPTH];
    for (size_t i = 0; i < sizeof(bytes);)
    {
        ssize_t n = read(STDIN_FILENO, bytes + i, sizeof(bytes) - i);
        CHECK(n > 0);
        i += n;
    }
    for (unsigned i = 0; i < sizeof(bytes); ++i)
        CHECK(bytes[i] == (unsigned char)i);
    read_next(0x5a);
    check_errors(1, 1);
    check_blocked_reader();
    CHECK(write(STDOUT_FILENO, "\nOK\n", 4) == 4);
    for (;;)
    {
    }
}
