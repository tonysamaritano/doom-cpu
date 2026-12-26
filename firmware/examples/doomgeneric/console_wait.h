/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include <nuttx/clock.h>
#include <sched.h>
#include <unistd.h>

#include "irq_timer.h"
#include "tic_clock.h"

static inline uint64_t console_wait(const struct tic_clock *clock)
{
    /* A one-tick sleep can span two tick boundaries. Yield near the
     * cutoff and give the shell a turn even when rendering ran late. */
    const uint64_t margin =
        (2ULL * IRQ_TIMER_HZ * USEC_PER_TICK + USEC_PER_SEC - 1) / USEC_PER_SEC;
    uint64_t deadline = tic_clock_next(clock);
    uint64_t now = timer_ticks();
    do
    {
        if (!tic_due(deadline, now) && deadline - now > margin)
            usleep(USEC_PER_TICK);
        else
            sched_yield();
        now = timer_ticks();
    } while (!tic_due(deadline, now));
    return now;
}
