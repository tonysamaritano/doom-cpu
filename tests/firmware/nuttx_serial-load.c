#include <nuttx/serial/serial.h>
#include <sched.h>
#include <semaphore.h>
#include <stdbool.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

#include "nuttx_test.h"
#include "nuttx_timing.h"

enum
{
    SIZE = 4096,
    BLOCK = 64
};
static unsigned char data[SIZE], input[SIZE];
static sem_t start, done;
static int total, calls, first, short_reads;
static bool echo;

// Measure available CPU with the same low-priority task during calibration
// and traffic. The host watches retirements without extra guest I/O.
static int spare(int argc, char **argv)
{
    for (;;)
    {
        MARK(probe_progress);
        __asm__ volatile(".rept 126\naddi r0,r0,0\n.endr" ::: "memory");
    }
}

static int receiver(int argc, char **argv)
{
    for (;;)
    {
        CHECK(sem_wait(&start) == 0);
        total = calls = first = short_reads = 0;
        while (total < SIZE)
        {
            int left = SIZE - total;
            int request = left < BLOCK ? left : BLOCK;
            ssize_t n = read(STDIN_FILENO, input + total, request);
            MARK(probe_read);
            if (n <= 0)
                break;
            CHECK(n <= request);
            if (!calls)
                first = n;
            ++calls;
            if (n < request)
                ++short_reads;
            if (echo)
                CHECK(write(STDOUT_FILENO, input + total, n) == n);
            total += n;
        }
        CHECK(sem_post(&done) == 0);
    }
}

static __attribute__((noinline)) void run(const char *prompt, int minimum,
                                          bool tx)
{
    struct termios settings = {0};
    CHECK(tcgetattr(STDIN_FILENO, &settings) == 0);
    cfmakeraw(&settings);
    int count = minimum ? minimum : 1;
    settings.c_cc[VMIN] = count;
    settings.c_cc[VTIME] = 1;
    CHECK(tcsetattr(STDIN_FILENO, TCSANOW, &settings) == 0);
    struct termios actual = {0};
    CHECK(tcgetattr(STDIN_FILENO, &actual) == 0);
    CHECK(actual.c_cc[VMIN] == count && actual.c_cc[VTIME] == 1);

    struct serial_icounter_s before, after;
    CHECK(ioctl(STDIN_FILENO, TIOCGICOUNT, (unsigned long)&before) == 0);
    if (minimum)
        CHECK(sem_post(&start) == 0);
    MARK(probe_phase);
    CHECK(write(STDOUT_FILENO, prompt, 6) == 6);
    if (tx)
    {
        MARK(probe_write);
        CHECK(write(STDOUT_FILENO, data, sizeof(data)) == sizeof(data));
        MARK(probe_written);
    }
    if (minimum)
        CHECK(sem_wait(&done) == 0);
    MARK(probe_received);
    CHECK(tcdrain(STDOUT_FILENO) == 0);
    MARK(probe_end);
    CHECK(ioctl(STDIN_FILENO, TIOCGICOUNT, (unsigned long)&after) == 0);

    // Always report the delivered prefix and drop counts on a short paste.
    int prefix = 0;
    while (prefix < total && data[prefix] == input[prefix])
        ++prefix;
    char line[128];
    int n = snprintf(line, sizeof(line), " %d %d %d %d %d %u %u %u\n", total,
                     prefix, calls, first, short_reads,
                     after.frame - before.frame, after.overrun - before.overrun,
                     after.buf_overrun - before.buf_overrun);
    CHECK(n > 0 && n < sizeof(line));
    CHECK(write(STDOUT_FILENO, line, n) == n);
    CHECK(tcdrain(STDOUT_FILENO) == 0);
}

int main(int argc, char **argv)
{
    CHECK(sem_init(&start, 0, 0) == 0);
    CHECK(sem_init(&done, 0, 0) == 0);
    CHECK(task_create("spare", 1, 2048, spare, NULL) > 0);
    CHECK(task_create("rx", CONFIG_INIT_PRIORITY + 1, 2048, receiver, NULL) >
          0);
    for (int i = 0; i < SIZE; ++i)
        data[i] = 'a' + (i * 31 + (i >> 4)) % 26;
    MARK(probe_begin);
    CHECK(usleep(80000) == 0);
    MARK(probe_base);
    run("tx000>", 0, true);
    run("rx001>", 1, false);
    run("rx064>", BLOCK, false);
    run("dx001>", 1, true);
    run("dx064>", BLOCK, true);
    // One task now returns each read immediately, as a terminal would.
    echo = true;
    run("echo1>", 1, false);
    CHECK(write(STDOUT_FILENO, "OK\n", 3) == 3);
    for (;;)
    {
    }
}
