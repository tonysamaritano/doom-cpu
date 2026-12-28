/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_buttons.h"
#include "console_port.h"

/* Keep one private copy across command cutoffs. The producer can fill
 * its entire queue while a tap is waiting for its release command. */
static struct button_sample front;
static bool pending, lost;
static unsigned initial_resyncs;

void console_buttons_start(struct console_game *game, uint32_t hz)
{
    /* Flushing can count an overflow that happened at the shell. */
    console_game_start(game, hz);
    initial_resyncs = rd32_buttons_stats().resyncs;
}

unsigned console_button_losses(void)
{
    return rd32_buttons_stats().resyncs - initial_resyncs;
}

unsigned console_buttons_finish(void)
{
    /* No more commands will pull a pending overflow out of the queue. */
    console_resync();
    return console_button_losses();
}

bool console_peek(struct input_sample *sample)
{
    if (!pending)
    {
        /* A resync supplies the latest held state at confirmation time.
         * The board counts it even if that state matches the old mask. */
        enum button_result result = game_take(&front);
        if (result == BUTTON_EMPTY)
            return false;
        lost = result == BUTTON_RESYNC;
        pending = true;
    }
    *sample = (struct input_sample){front.at, front.held};
    return true;
}

void console_pop(void)
{
    game_edge(front, lost);
    pending = false;
}

struct input_sample console_resync(void)
{
    pending = false;
    struct button_sample start = game_sync();
    game_edge(start, true);
    return (struct input_sample){start.at, start.held};
}
