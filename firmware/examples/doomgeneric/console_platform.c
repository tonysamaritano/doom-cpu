/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_buttons.h"
#include "console_display.h"
#include "console_image.h"
#include "console_port.h"
#include "console_wait.h"
#ifdef ARTY_STREAM
#include "console_remote.h"
#include <stdio.h>
#endif
#include "game.h"

#include "d_loop.h"
#include "doomgeneric.h"
#include "doomstat.h"
#include "i_timer.h"
#include "i_video.h"
#include "s_sound.h"
#include "texel_pipeline_v1.h"

#include <sched.h>
#include <stdlib.h>
#include <unistd.h>

extern const uint8_t __doom_wad_start[], __doom_wad_end[];
const uint8_t *doomgeneric_benchmark_wad;
size_t doomgeneric_benchmark_wad_size;
void D_Display(void);

static struct console_game game;
static bool playing;

void DG_Init(void)
{
}

void DG_SetWindowTitle(const char *title)
{
    (void)title;
}

int DG_GetKey(int *pressed, unsigned char *key)
{
    return console_get_key(&game, pressed, key);
}

void I_InitTimer(void)
{
}

int I_GetTime(void)
{
    return game.tics;
}

int I_GetTimeMS(void)
{
    return timer_ticks() / (IRQ_TIMER_HZ / 1000);
}

void I_Sleep(int ms)
{
    if (ms > 0)
        usleep(ms * 1000);
}

void I_WaitVBL(int count)
{
    I_Sleep(count * 1000 / 70);
}

static bool drain_game(void)
{
    return console_drain_tp1(&tp1_registers[TEXEL_PIPELINE_V1_REG_STATUS / 4]);
}

bool doom_release(void)
{
    /* The hook has sampled since boot, even if startup was cancelled. */
    if (game_stop_sampling() && playing)
    {
        playing = false;
        console_buttons_finish();
    }
    return game_release(drain_game);
}

int doom_run(void)
{
    if (!game_claim(drain_game))
        return EXIT_FAILURE;
#ifdef TBT_LAUNCHER
    struct game_image image = session_image();
    doomgeneric_benchmark_wad = image.bytes;
    doomgeneric_benchmark_wad_size = image.size;
#else
    doomgeneric_benchmark_wad = __doom_wad_start;
    doomgeneric_benchmark_wad_size =
        (uintptr_t)__doom_wad_end - (uintptr_t)__doom_wad_start;
#endif
    char *args[] = {
        "doomgeneric", "-iwad", (char *)CONSOLE_IWAD, "-warp",  "1",   "1",
        "-skill",      "3",     "-nosound",           "-nodeh", "-mb", "6",
        NULL};
    singletics = true;
    doomgeneric_Create(sizeof(args) / sizeof(*args) - 1, args);

    /* Give a waiting shell a chance to cancel startup before the first
     * input cutoff. A slow frame can require more than one command. */
#ifdef TBT_LAUNCHER
    remote_resume();
#elif defined(ARTY_STREAM)
    if (!remote_start())
        puts("Remote play unavailable, continuing locally");
#endif
    sched_yield();
    console_buttons_start(&game, IRQ_TIMER_HZ);
    playing = true;
    for (;;)
    {
        if (!game_continue(&game, drain_game))
            return EXIT_SUCCESS;
        I_StartFrame();
        console_advance(&game, console_wait(&game.input.clock));
        S_UpdateSounds(players[consoleplayer].mo);
        if (screenvisible)
            D_Display();
    }
}
