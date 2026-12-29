/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_home.h"
#include "console_remote.h"
#include "foreground.h"
#include "i_timer.h"
#include "indexed_frame.h"
#include "irq_timer.h"
#include "launcher.h"
#ifdef TBT_DASHBOARD
#include "doomstat.h"
#include "monitor.h"
#endif
#include "supervisor.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum
{
    TURNS = (1 << BUTTON_LEFT) | (1 << BUTTON_RIGHT),
    HOLD_TICKS = IRQ_TIMER_HZ / 1000 * 600
};

static uint64_t since;
static bool holding, requested, suppress, restart;
static uint16_t deferred;
static uint8_t palette[PALETTE_SIZE];

#ifdef TBT_DASHBOARD
// Deferred with the game. Ignore startup draws before the first tic.
static bool started;

void home_drawn(void)
{
    if (started)
        telemetry_frame(gamestate == GS_LEVEL && gameepisode == 1 &&
                        gamemap == 1);
}
#endif

void home_palette(const uint8_t *colors)
{
    memcpy(palette, colors, sizeof(palette));
}

// Called when a debounced sample is consumed, never on a lookahead.
// A dropped edge invalidates the entire interval.
void home_edge(struct button_sample sample, bool resync)
{
    bool pair = (sample.held & TURNS) == TURNS;
    if (resync)
    {
        deferred = 0;
        suppress = false;
        holding = false;
        restart = pair;
    }
    if (holding && !restart && sample.at - since >= HOLD_TICKS)
        requested = true;
    if (!pair)
        restart = false;
    if (pair && !holding)
        since = sample.at;
    holding = pair;
}

uint16_t home_controls(uint16_t held, uint64_t cutoff, bool menu)
{
    // Inspect local buttons before the viewer's controls are merged.
    unsigned turns = held & TURNS;
    if (restart)
    {
        // The level supplied after overflow can predate this input batch.
        since = cutoff;
        restart = false;
    }
    if (holding && cutoff - since >= HOLD_TICKS)
        requested = true;
    if (!menu)
    {
        suppress = false;
        deferred = 0;
        return turns == TURNS ? held & ~TURNS : held;
    }
    if (turns == TURNS)
        suppress = true;
    if (suppress)
    {
        deferred = 0;
        suppress = turns != 0;
        return held & ~TURNS;
    }
    // One tic of grace on Doom sliders. In play, single turns stay
    // immediate. A short menu tap still has a matching press and release.
    uint16_t previous = deferred;
    deferred = turns;
    return (held & ~TURNS) | previous;
}

bool home_continue(struct console_game *game, bool (*drain)(void))
{
    if (session_quitting())
        return false;
#ifdef TBT_DASHBOARD
    if (!started)
    {
        telemetry_play(false);
        started = true;
    }
#endif
    if (!requested)
        return true;
    requested = false;
    uint8_t *frame = malloc(FRAME_SIZE);
    if (!frame)
    {
        holding = false;
        puts("Not enough memory to pause");
        return true;
    }

    // No engine call can run while the child is in the launcher.
    // The snapshot belongs to the disposable game heap even on a kill.
    if (!foreground_release(frame))
        return false;
    remote_pause();
    if (!launcher_pause() || session_quitting())
        return false;
    if (!foreground_game(drain))
        return false;
    memcpy(foreground_pixels(GAME), frame, FRAME_SIZE);
    free(frame);
    foreground_palette(GAME, palette);
    foreground_present(GAME, false);
    if (!foreground_idle(GAME))
        return false;
    remote_resume();

    // Retain delivered keys so the first neutral command releases them.
    // Do not restart the engine, tic counter or level-load bookkeeping.
    struct input_sample start = console_resync();
    console_start(&game->input, tic_clock_start(start.at, game->hz, TICRATE),
                  start.held);
    puts("TBT RESUMED");
#ifdef TBT_DASHBOARD
    telemetry_play(true);
#endif
    return !session_quitting();
}
