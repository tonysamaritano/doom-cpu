/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "buttons.h"
#include "console_game.h"

/* Keep one private copy across command cutoffs. The producer can fill
 * its entire queue while a tap is waiting for its release command. */
static struct button_sample front;
static bool pending;

bool console_peek(struct input_sample *sample)
{
    if (!pending)
    {
        /* A resync supplies the latest held state at confirmation time.
         * The board counts it even if that state matches the old mask. */
        if (rd32_buttons_take(&front) == BUTTON_EMPTY)
            return false;
        pending = true;
    }
    *sample = (struct input_sample){front.at, front.held};
    return true;
}

void console_pop(void)
{
    pending = false;
}

struct input_sample console_resync(void)
{
    pending = false;
    struct button_sample start = rd32_buttons_flush();
    return (struct input_sample){start.at, start.held};
}
