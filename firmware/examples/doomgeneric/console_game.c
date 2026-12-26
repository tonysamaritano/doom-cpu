/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_game.h"
#include "d_loop.h"
#include "doomkeys.h"
#include "doomstat.h"
#include "i_timer.h"
#include "m_controls.h"

enum behavior
{
    HELD,
    PRESS
};

static const struct
{
    unsigned char key;
    enum behavior behavior;
} bindings[] = {
    [BUTTON_FIRE] = {KEY_FIRE, HELD},
    [BUTTON_USE] = {KEY_USE, HELD},
    [BUTTON_FORWARD] = {KEY_UPARROW, HELD},
    [BUTTON_PAUSE] = {KEY_PAUSE, PRESS},
    [BUTTON_BACK] = {KEY_DOWNARROW, HELD},
    [BUTTON_LEFT] = {KEY_LEFTARROW, HELD},
    [BUTTON_RIGHT] = {KEY_RIGHTARROW, HELD},
    [BUTTON_MENU] = {KEY_ESCAPE, PRESS},
    [BUTTON_MAP] = {KEY_TAB, PRESS},
};

_Static_assert(sizeof(bindings) / sizeof(bindings[0]) == BUTTON_COUNT &&
                   BUTTON_COUNT <= 16,
               "every console control needs a binding and a bit");

void console_game_start(struct console_game *game, uint32_t hz)
{
    /* The engine routes the same key to the menu before gameplay. */
    key_menu_forward = key_menu_confirm = bindings[BUTTON_FIRE].key;
    struct input_sample start = console_resync();
    game->hz = hz;
    console_start(&game->input, tic_clock_start(start.at, hz, TICRATE),
                  start.held);

    /* G_DoLoadLevel clears gamekeydown. Replay movement and held actions.
     * A held toggle or menu selection must be released before reuse. */
    game->delivered = game->changed = 0;
    game->menu_fire = game->menu_fire && (start.held & (1u << BUTTON_FIRE));
    for (unsigned i = 0; i < BUTTON_COUNT; ++i)
        if (bindings[i].behavior == PRESS ||
            (i == BUTTON_FIRE && game->menu_fire))
            game->delivered |= start.held & (1u << i);
}

int console_get_key(struct console_game *game, int *pressed, unsigned char *key)
{
    if (!game->changed)
        return 0;
    int index = __builtin_ctz(game->changed);
    *key = bindings[index].key;
    *pressed = (game->delivered >> index) & 1;
    if (index == BUTTON_FIRE)
        game->menu_fire = *pressed && menuactive;
    game->changed &= game->changed - 1;
    return 1;
}

void console_advance(struct console_game *game, uint64_t now)
{
    console_poll(&game->input, now);
    uint16_t held;
    while (console_command(&game->input, &held))
    {
        held &= (1u << BUTTON_COUNT) - 1;
        game->changed = game->delivered ^ held;
        game->delivered = held;
        int level = levelstarttic;
        ++game->tics;
        TryRunTics();
        if (levelstarttic != level)
        {
            /* Cancel the old batch and exclude the load from play time. */
            ++game->restarts;
            console_game_start(game, game->hz);
        }
    }
}
