#include <nuttx/clock.h>
#include <nuttx/irq.h>
#include <sched.h>
#include <semaphore.h>
#include <termios.h>
#include <unistd.h>

#include "../../firmware/nuttx/boards/common/irq_timer.h"
#include "nuttx_test.h"
#include "nuttx_timing.h"

enum
{
    SAMPLES = 32
};
static sem_t done, start;
static volatile bool hold_tx;

// Withhold only the TX enable until the high priority writer blocks.
// The real UART, device locks, tick and handlers run unmodified.
void __real_up_enable_irq(int irq);
void __wrap_up_enable_irq(int irq)
{
    if (irq != IRQ_UART_TX_LINE || !hold_tx)
        __real_up_enable_irq(irq);
}

static int worker(int argc, char **argv)
{
    for (unsigned sample = 0; sample < SAMPLES; ++sample)
    {
        unsigned char data[IRQ_UART_RX_DEPTH];
        for (size_t i = 0; i < sizeof(data);)
        {
            ssize_t n = read(STDIN_FILENO, data + i, sizeof(data) - i);
            CHECK(n > 0);
            i += n;
        }
        MARK(sweep_received);
        for (unsigned i = 0; i < sizeof(data); ++i)
            CHECK(data[i] == i);
        CHECK(!sem_post(&done));
    }
    // One more than the usable TX ring forces a real writer wakeup.
    static unsigned char data[256];
    for (unsigned i = 0; i < sizeof(data); ++i)
        data[i] = 'a' + i % 26;
    for (;;)
    {
        CHECK(!sem_wait(&start));
        CHECK(write(STDOUT_FILENO, data, sizeof(data)) == sizeof(data));
        MARK(sweep_sent);
        CHECK(!sem_post(&done));
    }
}

int main(int argc, char **argv)
{
    struct termios settings = {0};
    CHECK(tcgetattr(STDIN_FILENO, &settings) == 0);
    cfmakeraw(&settings);
    settings.c_cc[VMIN] = 1;
    settings.c_cc[VTIME] = 0;
    CHECK(tcsetattr(STDIN_FILENO, TCSANOW, &settings) == 0);
    CHECK(sem_init(&done, 0, 0) == 0);
    CHECK(sem_init(&start, 0, 0) == 0);
    CHECK(task_create("serial", CONFIG_INIT_PRIORITY + 1, 2048, worker, NULL) >
          0);
    const uint32_t period =
        (uint64_t)IRQ_TIMER_HZ * CONFIG_USEC_PER_TICK / USEC_PER_SEC;

    // The compare registers are write-only. Find the tick grid once.
    // The observer scores actual deadlines, not this estimate.
    up_disable_irq(IRQ_TIMER_LINE);
    while (!(timer_word(IRQ_TIMER_PENDING) & IRQ_TIMER))
    {
    }
    uint32_t target = timer_word(IRQ_TIMER_COUNT_LO);
    up_enable_irq(IRQ_TIMER_LINE);
    for (unsigned i = 0; i < 2 * SAMPLES; ++i)
    {
        bool rx = i < SAMPLES;
        if (rx)
        {
            up_disable_irq(IRQ_UART_RX_LINE);
            CHECK(write(STDOUT_FILENO, ">", 1) == 1);
        }
        else
        {
            hold_tx = true;
            CHECK(!sem_post(&start));
            hold_tx = false;
        }
        // Leave the source masked until the queue is full and both caches
        // are cold. Move the unmask across one more slice of the tick.
        displace_data();
        displace_instructions();
        target += period;
        uint32_t release = target - (1 + i % SAMPLES) * 256;
        while ((int32_t)(timer_word(IRQ_TIMER_COUNT_LO) - release) < 0)
        {
        }
        MARK(sweep_release);
        up_enable_irq(rx ? IRQ_UART_RX_LINE : IRQ_UART_TX_LINE);
        CHECK(sem_wait(&done) == 0);
        MARK(sweep_done);
        if (!rx)
        {
            // Finish the previous burst before withholding the next enable.
            volatile const uint8_t *uart =
                (volatile const uint8_t *)(uintptr_t)UART0_BASE;
            while ((timer_word(IRQ_TIMER_ENABLE) & IRQ_UART_TX) ||
                   !(uart[IRQ_UART_STATUS] & IRQ_UART_TX_IDLE))
            {
            }
        }
    }
    CHECK(write(STDOUT_FILENO, "\nOK\n", 4) == 4);
    for (;;)
    {
    }
}
