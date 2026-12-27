/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Test link only. Keep NSH, its tick and the real headless display service.
 * Advance Doom time once per command, independent of the simulated CPU. */
#include "d_loop.h"
#include "doomgeneric.h"
#include "doomstat.h"
#include "i_timer.h"

#include <stdint.h>
#include <stdlib.h>

extern const uint8_t __doom_wad_start[], __doom_wad_end[];
extern const uint8_t *doomgeneric_benchmark_wad;
extern size_t doomgeneric_benchmark_wad_size;

static unsigned elapsed_ms;

int __wrap_I_GetTime(void)
{
    return elapsed_ms * TICRATE / 1000;
}

int __wrap_I_GetTimeMS(void)
{
    return elapsed_ms;
}

int __wrap_doom_run(void)
{
    doomgeneric_benchmark_wad = __doom_wad_start;
    doomgeneric_benchmark_wad_size =
        (uintptr_t)__doom_wad_end - (uintptr_t)__doom_wad_start;
    char *args[] = {"doomgeneric", "-iwad",  "doom1.wad", "-timedemo", "demo1",
                    "-nosound",    "-nodeh", "-mb",       "6",         NULL};
    doomgeneric_Create(sizeof(args) / sizeof(args[0]) - 1, args);

    // Create draws tic one. Stop before Doom reports demo completion
    // through I_Error, exactly as in the bare DEMO1 benchmark.
    for (unsigned frame = 1;; ++frame)
    {
        if (gameepisode != 1 || gamemap != 5 || gamestate != GS_LEVEL ||
            !demoplayback || gametic != (int)frame)
            return EXIT_FAILURE;
        if (frame == 5026)
            return EXIT_SUCCESS;
        elapsed_ms = frame * 1000 / TICRATE;
        doomgeneric_Tick();
    }
}
