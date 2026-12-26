#include <nuttx/clock.h>
#include <nuttx/irq.h>
#include <rd32_soc.h>

#include "nuttx_test.h"
#include "nuttx_timing.h"

extern void fixed_work(unsigned iterations);

static __attribute__((noinline)) void walk(unsigned iterations)
{
    MARK(bench_walk_begin);
    while (iterations--)
    {
        displace_data();
        displace_instructions();
    }
    MARK(bench_walk_end);
}

// Leave catch-up outside both windows and prime the same path each time.
static void prime(void (*work)(unsigned), unsigned warmup)
{
    clock_t start = clock_systime_ticks();
    while (clock_systime_ticks() == start)
    {
    }
    work(warmup);
}

static void compare(void (*work)(unsigned), unsigned warmup, unsigned loops)
{
    prime(work, warmup);
    up_disable_irq(IRQ_TIMER_LINE);
    clock_t start = clock_systime_ticks();
    work(loops);
    CHECK(clock_systime_ticks() == start);
    up_enable_irq(IRQ_TIMER_LINE);

    prime(work, warmup);
    start = clock_systime_ticks();
    work(loops);
    CHECK(clock_systime_ticks() > start);
}

void test_idle(void)
{
    compare(fixed_work, 128, 275000);
    compare(walk, 3, 1400);
    up_puts("Tick cost verified");
}
