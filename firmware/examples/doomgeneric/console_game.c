/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_game.h"
#ifdef TBT_STORAGE
#include "saves.h"
#endif
#include "console_home.h"
#ifdef ARTY_STREAM
#include "console_remote.h"
#include "d_event.h"
#include "protocol.h"
#endif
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
#ifdef ARTY_STREAM
    [STREAM_STRAFE_LEFT] = {KEY_STRAFE_L, HELD},
    [STREAM_STRAFE_RIGHT] = {KEY_STRAFE_R, HELD},
    [STREAM_RUN] = {KEY_RSHIFT, HELD},
    [STREAM_STRAFE] = {KEY_RALT, HELD},
    [STREAM_ENTER] = {KEY_ENTER, PRESS},
    [STREAM_BACKSPACE] = {KEY_BACKSPACE, PRESS},
    [STREAM_YES] = {'y', PRESS},
    [STREAM_NO] = {'n', PRESS},
    [STREAM_WEAPON1] = {'1', PRESS},
    [STREAM_WEAPON2] = {'2', PRESS},
    [STREAM_WEAPON3] = {'3', PRESS},
    [STREAM_WEAPON4] = {'4', PRESS},
    [STREAM_WEAPON5] = {'5', PRESS},
    [STREAM_WEAPON6] = {'6', PRESS},
    [STREAM_WEAPON7] = {'7', PRESS},
#endif
};

#ifdef ARTY_STREAM
_Static_assert(STREAM_STRAFE_LEFT == (int)BUTTON_COUNT &&
                   sizeof(bindings) / sizeof(bindings[0]) == STREAM_KEY_COUNT &&
                   STREAM_KEY_COUNT < 32,
               "remote controls extend the button mask");
#else
_Static_assert(sizeof(bindings) / sizeof(bindings[0]) == BUTTON_COUNT &&
                   BUTTON_COUNT <= 16,
               "every console control needs a binding and a bit");
#endif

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
        held = home_controls(held, game->input.cutoffs[game->input.next - 1],
                             menuactive);
#ifdef ARTY_STREAM
        int yaw;
        uint32_t keys = held | remote_command((uint32_t)now, &yaw);
        if (menuactive && (keys & ((1u << STREAM_ENTER) | (1u << STREAM_YES))))
        {
            keys |= 1u << BUTTON_FIRE;
#ifdef TBT_STORAGE
            // The name editor accepts Fire. Do not send a second
            // confirmation for the same Enter press.
            keys &= ~(1u << STREAM_ENTER);
#endif
        }
        if (yaw && !menuactive)
        {
            event_t motion = {.type = ev_mouse, .data2 = yaw};
            D_PostEvent(&motion);
        }
#else
        uint16_t keys = held;
#endif
        game->changed = game->delivered ^ keys;
        game->delivered = keys;
        int level = levelstarttic;
        ++game->tics;
        TryRunTics();
#ifdef TBT_STORAGE
        if (saves_resync())
        {
            // Storage blocks the current tic. As on resume, discard
            // input collected during the wait and rebase the deadline.
            remote_resume();
            struct input_sample start = console_resync();
            console_start(&game->input,
                          tic_clock_start(start.at, game->hz, TICRATE),
                          start.held);
        }
#endif
        if (levelstarttic != level)
        {
            /* Cancel the old batch and exclude the load from play time. */
            ++game->restarts;
            console_game_start(game, game->hz);
        }
    }
}
