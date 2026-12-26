/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_input.h"

static void reset_history(struct console_input *input, uint64_t epoch)
{
    for (unsigned i = 0; i < MAX_DEFERRAL; ++i)
        input->past[i] = epoch;
}

void console_start(struct console_input *input, struct tic_clock clock,
                   uint16_t held)
{
    input->clock = clock;
    input->next = input->count = 0;
    input->held = held;
    reset_history(input, clock.deadline);
}

static void reconcile(struct console_input *input, uint64_t through)
{
    struct input_sample sample;
    while (console_peek(&sample) && tic_due(sample.at, through))
    {
        input->held = sample.held;
        ++input->discarded;
        console_pop();
    }
}

/* Sample time once per batch. After a long stall keep only the newest
 * interval. Its press and release must still produce a visible tap. */
void console_poll(struct console_input *input, uint64_t now)
{
    input->next = input->count = 0;
    struct tic_clock *clock = &input->clock;
    while (input->count < MAX_CATCH_UP && tic_clock_take(clock, now))
        input->cutoffs[input->count++] = clock->deadline;

    uint64_t omitted = clock->deadline;
    if (input->count < MAX_CATCH_UP || !tic_clock_take(clock, now))
        return;

    /* Whole seconds repeat the same fractional phase. Even a very long
     * pause leaves less than a second of individual cutoffs to visit. */
    uint32_t hz = clock->whole * clock->rate + clock->fraction;
    uint64_t seconds = (now - clock->deadline) / hz;
    input->dropped_tics += MAX_CATCH_UP + seconds * clock->rate;
    omitted += seconds * hz;
    clock->deadline += seconds * hz;
    for (;;)
    {
        uint64_t previous = clock->deadline;
        if (!tic_clock_take(clock, now))
            break;
        omitted = previous;
        ++input->dropped_tics;
    }
    reconcile(input, omitted);
    /* Older cutoffs may now be more than half a counter behind. */
    reset_history(input, omitted);
    input->cutoffs[0] = clock->deadline;
    input->count = 1;
}

bool console_command(struct console_input *input, uint16_t *held)
{
    if (input->next == input->count)
        return false;
    uint64_t due = input->cutoffs[input->next++];
    uint16_t changed = 0;
    struct input_sample sample;
    while (console_peek(&sample) && tic_due(sample.at, due))
    {
        uint16_t flip = sample.held ^ input->held;
        if (flip & changed)
        {
            /* Preserve the whole chord for the next command. Limit the
             * age of this sample even when other keys keep changing. */
            if (tic_due(sample.at, input->past[0]))
            {
                ++input->losses;
                reconcile(input, due);
            }
            break;
        }
        input->held = sample.held;
        changed |= flip;
        console_pop();
    }
    for (unsigned i = 1; i < MAX_DEFERRAL; ++i)
        input->past[i - 1] = input->past[i];
    input->past[MAX_DEFERRAL - 1] = due;
    *held = input->held;
    return true;
}
