/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include "console_input.h"

/* Logical controls, independent of the board's pin order and polarity. */
enum console_button
{
    BUTTON_FIRE,
    BUTTON_USE,
    BUTTON_FORWARD,
    BUTTON_PAUSE,
    BUTTON_BACK,
    BUTTON_LEFT,
    BUTTON_RIGHT,
    BUTTON_MENU,
    BUTTON_MAP,
    BUTTON_COUNT
};

struct console_game
{
    struct console_input input;
    uint32_t hz, tics, restarts;
#ifdef ARTY_STREAM
    uint32_t delivered, changed;
#else
    uint16_t delivered, changed;
#endif
    bool menu_fire;
};

/* The provider discards old samples and takes one coherent snapshot. */
struct input_sample console_resync(void);

/* Zero-initialize once. Set singletics before engine startup, then call
 * console_game_start after the initial frame. */
void console_game_start(struct console_game *game, uint32_t hz);
void console_advance(struct console_game *game, uint64_t now);
int console_get_key(struct console_game *game, int *pressed,
                    unsigned char *key);
