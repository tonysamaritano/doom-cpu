/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_game.h"
#include "d_event.h"
#include "d_loop.h"
#include "d_main.h"
#include "doomdef.h"
#include "doomgeneric.h"
#include "doomkeys.h"
#include "doomstat.h"
#include "g_game.h"
#include "i_timer.h"
#include "i_video.h"

#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

static const unsigned char keys[] = {KEY_FIRE, KEY_USE, KEY_UPARROW, KEY_PAUSE};
static struct console_game game;
static struct input_sample initial;
static struct input_sample samples[64];
static unsigned head, tail, steps, reads;

struct input_sample console_resync(void)
{
    head = tail = 0;
    return initial;
}

bool console_peek(struct input_sample *sample)
{
    if (head == tail)
        return false;
    *sample = samples[head];
    return true;
}

void console_pop(void)
{
    if (head == tail)
        abort();
    ++head;
}

int I_GetTime(void)
{
    ++reads;
    return (int)game.tics;
}

int DG_GetKey(int *pressed, unsigned char *key)
{
    /* No engine input poll for a skipped deadline. */
    if (reads != steps + 1 || game.tics != steps + 1)
        abort();
    return console_get_key(&game, pressed, key);
}

static void record(ticcmd_t *cmd, boolean *ingame)
{
    if (!ingame[0] || cmd->sidemove || cmd->angleturn || game.changed ||
        game.tics != steps + 1 || reads != game.tics || gametic != (int)steps)
        abort();
    printf("%d/%u ", cmd->forwardmove, (unsigned)cmd->buttons);
    ++steps;
}

static void menu(void)
{
}

static void restart(uint32_t hz, uint64_t epoch, uint16_t level)
{
    /* Model the key clear at level load without requiring a WAD. */
    for (unsigned i = 0; i < sizeof(keys); ++i)
    {
        event_t up = {.type = ev_keyup, .data1 = keys[i]};
        G_Responder(&up);
    }
    initial = (struct input_sample){epoch, level};
    console_game_start(&game, hz);
}

static void poll_commands(uint64_t now)
{
    console_advance(&game, now);
    if (steps != game.tics || gametic != (int)steps || reads != steps ||
        game.changed || game.restarts)
        abort();
    printf("| %" PRIu64 " %" PRIu64 " %" PRIu64 " %u\n",
           game.input.dropped_tics, game.input.discarded, game.input.losses,
           tail - head);
}

int main(void)
{
    loop_interface_t api = {D_ProcessEvents, G_BuildTiccmd, record, menu};
    net_gamesettings_t settings = {0};
    D_RegisterLoopCallbacks(&api);
    D_StartNetGame(&settings, NULL);
    singletics = true;
    gamestate = GS_LEVEL;

    char action;
    uint32_t hz;
    uint64_t at;
    unsigned level;
    if (scanf("%" SCNu32, &hz) != 1 || hz < TICRATE)
        return 1;
    while (scanf(" %c", &action) == 1)
    {
        if (scanf("%" SCNu64 "%u", &at, &level) != 2 ||
            level >= 1u << sizeof(keys))
            return 1;
        if (action == 'R')
            restart(hz, at, level);
        else if (action == 'E' && tail < sizeof(samples) / sizeof(samples[0]))
            samples[tail++] = (struct input_sample){at, level};
        else if (action == 'P')
            poll_commands(at);
        else
            return 1;
    }
    return ferror(stdin) || ferror(stdout);
}

/* Link the native engine without opening game data or a display. */
uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];
const uint8_t *doomgeneric_benchmark_wad;
size_t doomgeneric_benchmark_wad_size;
void DG_Init(void)
{
    abort();
}
void DG_DrawFrame(void)
{
    abort();
}
void DG_SetWindowTitle(const char *title)
{
    abort();
}
void I_InitTimer(void)
{
    abort();
}
int I_GetTimeMS(void)
{
    abort();
}
void I_Sleep(int ms)
{
    abort();
}
void I_WaitVBL(int count)
{
    abort();
}
