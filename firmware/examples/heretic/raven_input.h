/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once
#include "protocol.h"
#include <stdbool.h>

// Keep INP1 unchanged. Expand chords before edge detection so releasing
// the modifier first also releases the corresponding Heretic action.
static const unsigned char raven_chords[] = {
    STREAM_FORWARD,      STREAM_BACK, STREAM_STRAFE_LEFT,
    STREAM_STRAFE_RIGHT, STREAM_USE,  STREAM_ENTER};
enum
{
    RAVEN_ACTIONS = sizeof(raven_chords) / sizeof(raven_chords[0])
};
_Static_assert(STREAM_KEY_COUNT + RAVEN_ACTIONS <= 32, "input mask");

static inline uint32_t raven_keys(uint32_t keys, bool menu)
{
    if (!menu && (keys & (1u << STREAM_BACKSPACE)))
    {
        keys &= ~(1u << STREAM_BACKSPACE);
        for (unsigned i = 0; i < RAVEN_ACTIONS; ++i)
        {
            uint32_t bit = 1u << raven_chords[i];
            if (keys & bit)
                keys = (keys & ~bit) | (1u << (STREAM_KEY_COUNT + i));
        }
    }
    return keys;
}

static inline uint32_t raven_movement(void)
{
    return (1u << STREAM_FORWARD) | (1u << STREAM_BACK) | (1u << STREAM_LEFT) |
           (1u << STREAM_RIGHT) | (1u << STREAM_STRAFE_LEFT) |
           (1u << STREAM_STRAFE_RIGHT) | (1u << STREAM_STRAFE) |
           (1u << STREAM_RUN) | (1u << STREAM_BACKSPACE);
}

static inline uint32_t raven_after_load(uint32_t delivered)
{
    // Both plain movement and its modified form need a new keydown
    // after G_DoLoadLevel. Center and drop remain one-shot actions.
    uint32_t movement = raven_movement();
    return delivered & ~(movement | raven_keys(movement, false));
}
