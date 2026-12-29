/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include "console_game.h"

#ifdef TBT_LAUNCHER
#include "buttons.h"

void home_palette(const uint8_t *colors);
void home_edge(struct button_sample sample, bool resync);
uint16_t home_controls(uint16_t held, uint64_t cutoff, bool menu);
bool home_continue(struct console_game *game, bool (*drain)(void));
#ifdef TBT_DASHBOARD
void home_drawn(void);
#endif
#else
static inline uint16_t home_controls(uint16_t held, uint64_t cutoff, bool menu)
{
    (void)cutoff;
    (void)menu;
    return held;
}
#endif
