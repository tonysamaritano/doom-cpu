#include <nuttx/sched.h>
#include <sched.h>
#include <semaphore.h>

#include "nuttx_test.h"

enum
{
    PRIME = 4,
    SAMPLES = 32,
    TOTAL = PRIME + 4 * SAMPLES,
    LINE_BYTES = 64,
    LINES = 512
};

static sem_t gate;
static volatile unsigned returned;
static _Alignas(LINE_BYTES) volatile uint32_t
    displacement[LINES][LINE_BYTES / sizeof(uint32_t)];
extern void displace_instructions(void);

// The observer watches these retirements without any timing calls in the guest.
#define MARK(n) __asm__(".globl " #n "\n" #n ":\n addi r0,r0,0" ::: "memory")

static int waiter(int argc, char **argv)
{
    for (unsigned n = 0; n < TOTAL; ++n)
    {
        int rc = sem_wait(&gate);
        MARK(bench_received);
        CHECK(rc == 0 && returned == n);
        returned = n + 1;
    }
    return 0;
}

void test_handoff(void)
{
    CHECK(sem_init(&gate, 0, 0) == 0);
    pid_t child =
        task_create("waiter", CONFIG_INIT_PRIORITY + 1, 2048, waiter, NULL);
    CHECK(child > 0);
    for (unsigned n = 0; n < TOTAL; ++n)
    {
        if (n >= PRIME)
        {
            unsigned phase = (n - PRIME) / SAMPLES;
            switch (phase)
            {
            case 0:
                MARK(bench_warm);
                break;
            case 1:
                MARK(bench_data);
                break;
            case 2:
                MARK(bench_instructions);
                break;
            case 3:
                MARK(bench_both);
                break;
            }
            if (phase & 1)
                for (unsigned i = 0; i < LINES; ++i)
                    (void)displacement[i][0];
            if (phase & 2)
                displace_instructions();
        }
        CHECK(sem_post(&gate) == 0);
        CHECK(returned == n + 1);
    }
    CHECK(!nxsched_get_tcb(child));
    CHECK(sem_destroy(&gate) == 0);
    up_puts("Handoffs verified");
}
