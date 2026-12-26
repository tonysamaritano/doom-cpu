/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include <stdbool.h>
#include <stdint.h>

struct tic_clock
{
    uint64_t deadline;
    uint32_t whole;
    uint16_t fraction, rate, phase;
};

/* The free-running counter must supply at least one count per game tic.
 * Starting with rate - 1 rounds each absolute deadline up. */
static inline struct tic_clock tic_clock_start(uint64_t epoch, uint32_t hz,
                                               uint16_t rate)
{
    return (struct tic_clock){.deadline = epoch,
                              .whole = hz / rate,
                              .fraction = hz % rate,
                              .rate = rate,
                              .phase = rate - 1};
}

/* Drain one sampled time in order. Each success leaves the inclusive
 * input cutoff in deadline. Calls must be less than half a counter apart. */
static inline bool tic_clock_take(struct tic_clock *clock, uint64_t now)
{
    uint32_t phase = clock->phase + clock->fraction;
    uint64_t next = clock->deadline + clock->whole;
    if (phase >= clock->rate)
    {
        phase -= clock->rate;
        ++next;
    }
    if (now - next > UINT64_MAX / 2)
        return false;
    clock->deadline = next;
    clock->phase = phase;
    return true;
}
