/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include "console_game.h"
#include "doomstat.h"
#include "p_local.h"

#include <stdio.h>

extern int prndindex;

/* The native walk and the guest report the same fields after D_Display.
 * Keep the values, not pointers into the engine's next frame. */
struct doom_state
{
    unsigned tic, held;
    int engine_tic, forward, side, turn;
    unsigned buttons;
    int x, y, z;
    unsigned angle;
    int health, ammo, level, random_index, pause, menu, map;
};

static inline struct doom_state capture_state(const struct console_game *game)
{
    const player_t *p = &players[0];
    return (struct doom_state){
        game->tics,       game->input.held, gametic,        p->cmd.forwardmove,
        p->cmd.sidemove,  p->cmd.angleturn, p->cmd.buttons, p->mo->x,
        p->mo->y,         p->mo->z,         p->mo->angle,   p->health,
        p->ammo[am_clip], leveltime,        prndindex,      paused,
        menuactive,       automapactive,
    };
}

static inline void print_state(const struct doom_state *s)
{
    printf("T %u %u %d %d %d %d %u %d %d %d %u %d %d %d %d %d %d %d", s->tic,
           s->held, s->engine_tic, s->forward, s->side, s->turn, s->buttons,
           s->x, s->y, s->z, s->angle, s->health, s->ammo, s->level,
           s->random_index, s->pause, s->menu, s->map);
}
