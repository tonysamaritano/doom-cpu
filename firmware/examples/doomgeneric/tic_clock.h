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

/* Compare times less than half a counter apart, including across wrap. */
static inline bool tic_due(uint64_t at, uint64_t now)
{
    return now - at <= UINT64_MAX / 2;
}

static inline uint64_t tic_clock_next(const struct tic_clock *clock)
{
    return clock->deadline + clock->whole +
           (clock->phase + clock->fraction >= clock->rate);
}

/* Drain one sampled time in order. Each success leaves the inclusive
 * input cutoff in deadline. Calls must be less than half a counter apart. */
static inline bool tic_clock_take(struct tic_clock *clock, uint64_t now)
{
    uint64_t next = tic_clock_next(clock);
    if (!tic_due(next, now))
        return false;
    uint32_t phase = clock->phase + clock->fraction;
    if (phase >= clock->rate)
        phase -= clock->rate;
    clock->deadline = next;
    clock->phase = (uint16_t)phase; /* Reduced below rate. */
    return true;
}
