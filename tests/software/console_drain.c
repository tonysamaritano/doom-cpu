/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_display.h"

#include <stdio.h>
#include <stdlib.h>

enum
{
    LIMIT = 100
};

static volatile uint32_t status;
static uint32_t start, finish;
static unsigned reads;

/* Preemption spans the entire wait. The new state is visible only when
 * the task resumes and reads the counter again. */
static uint32_t counter(void)
{
    if (++reads == 1)
        return start;
    if (reads != 2)
    {
        fputs("Polled past the deadline\n", stderr);
        exit(EXIT_FAILURE);
    }
    status = finish;
    return start + LIMIT + 1;
}

static void delayed(uint32_t first, uint32_t last, bool expected)
{
    start = first;
    finish = last;
    status = TEXEL_PIPELINE_V1_STATUS_BUSY;
    reads = 0;
    bool result = console_poll_tp1(&status, counter, LIMIT);
    if (reads != 2 || result != expected)
    {
        fprintf(stderr, "Start %u, final status %u, reads %u, success %d\n",
                first, last, reads, result);
        exit(EXIT_FAILURE);
    }
}

int main(void)
{
    const uint32_t starts[] = {0, UINT32_MAX - LIMIT / 2};
    for (unsigned i = 0; i < sizeof(starts) / sizeof(starts[0]); ++i)
    {
        delayed(starts[i], 0, true);
        delayed(starts[i], TEXEL_PIPELINE_V1_STATUS_BUSY, false);
        delayed(starts[i], TEXEL_PIPELINE_V1_STATUS_ERROR, false);
    }
    return EXIT_SUCCESS;
}
