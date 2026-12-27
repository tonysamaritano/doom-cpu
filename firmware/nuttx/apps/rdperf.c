// Sample the cached SoC, including the idle task and interrupt handlers.
#include <nuttx/irq.h>
#include <rd32_soc.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

enum counter
{
    CLOCKS,
    RETIRED,
    I_REQUESTS,
    I_MISSES,
    I_WAIT,
    D_REQUESTS,
    D_MISSES,
    D_WAIT,
    COUNT
};

_Static_assert(PERF_SIZE == COUNT * sizeof(uint32_t),
               "Unexpected performance aperture");

static void sample(uint32_t values[COUNT])
{
    const volatile uint32_t *regs =
        (const volatile uint32_t *)(uintptr_t)PERF_BASE;
    // Reading word zero latches all counters. Keep another reader from
    // replacing the snapshot until the last word has been collected.
    irqstate_t state = enter_critical_section();
    for (int i = 0; i < COUNT; ++i)
        values[i] = regs[i];
    leave_critical_section(state);
}

int rdperf_main(int argc, char **argv)
{
    (void)argv;
    if (argc != 1)
    {
        puts("Usage: rdperf");
        return EXIT_FAILURE;
    }
    uint32_t start[COUNT], delta[COUNT];
    sample(start);
    if (usleep(100000) < 0)
        return EXIT_FAILURE;
    sample(delta);
    for (int i = 0; i < COUNT; ++i)
        delta[i] -= start[i];
    if (!delta[RETIRED])
        return EXIT_FAILURE;

    unsigned cpi =
        (100ULL * delta[CLOCKS] + delta[RETIRED] / 2) / delta[RETIRED];
    printf("cycles %u retired %u CPI %u.%02u\n", (unsigned)delta[CLOCKS],
           (unsigned)delta[RETIRED], cpi / 100, cpi % 100);
    printf("I requests %u misses %u wait %u\n", (unsigned)delta[I_REQUESTS],
           (unsigned)delta[I_MISSES], (unsigned)delta[I_WAIT]);
    printf("D requests %u misses %u wait %u\n", (unsigned)delta[D_REQUESTS],
           (unsigned)delta[D_MISSES], (unsigned)delta[D_WAIT]);
    return EXIT_SUCCESS;
}
