/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include "tic_clock.h"

struct input_sample
{
    uint64_t at;
    uint16_t held;
};

/* One consumer. The front must stay stable until popped. */
bool console_peek(struct input_sample *sample);
void console_pop(void);

enum
{
    MAX_CATCH_UP = 8,
    MAX_DEFERRAL = 3
};

struct console_input
{
    struct tic_clock clock;
    uint64_t cutoffs[MAX_CATCH_UP], past[MAX_DEFERRAL];
    unsigned next, count;
    uint16_t held;
    uint64_t dropped_tics, discarded, losses;
};

/* Zero-initialize once. Keep cumulative counters across level restarts.
 * Start each level with a fresh clock and the current physical state.
 * The caller flushes old samples and restores the key delivery state. */
void console_start(struct console_input *input, struct tic_clock clock,
                   uint16_t held);
void console_poll(struct console_input *input, uint64_t now);
bool console_command(struct console_input *input, uint16_t *held);
