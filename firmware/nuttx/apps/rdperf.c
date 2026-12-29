// Sample the cached SoC, including the idle task and interrupt handlers.
#include "rd32_perf.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int rdperf_main(int argc, char **argv)
{
    (void)argv;
    if (argc != 1)
    {
        puts("Usage: rdperf");
        return EXIT_FAILURE;
    }
    uint32_t start[COUNTERS], delta[COUNTERS];
    rd32_perf_snapshot(start);
    if (usleep(100000) < 0)
        return EXIT_FAILURE;
    rd32_perf_snapshot(delta);
    for (int i = 0; i < COUNTERS; ++i)
        delta[i] -= start[i];
    if (!delta[RETIRED])
        return EXIT_FAILURE;

    unsigned cpi =
        (100ULL * delta[CYCLES] + delta[RETIRED] / 2) / delta[RETIRED];
    printf("cycles %u retired %u CPI %u.%02u\n", (unsigned)delta[CYCLES],
           (unsigned)delta[RETIRED], cpi / 100, cpi % 100);
    printf("I requests %u misses %u wait %u\n", (unsigned)delta[I_REQUESTS],
           (unsigned)delta[I_MISSES], (unsigned)delta[I_WAIT]);
    printf("D requests %u misses %u wait %u\n", (unsigned)delta[D_REQUESTS],
           (unsigned)delta[D_MISSES], (unsigned)delta[D_WAIT]);
    return EXIT_SUCCESS;
}
