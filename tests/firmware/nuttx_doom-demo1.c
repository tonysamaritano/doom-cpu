/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Test link only. Keep NSH, its tick and the real headless display service.
 * Advance Doom time once per command, independent of the simulated CPU. */
#ifdef ARTY_STREAM
#include "buttons.h"
#include "console_display.h"
#include "lcd.h"
#include <unistd.h>
#endif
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
#ifdef ARTY_STREAM
    const uint8_t peer[] = {2, 0x52, 0x44, 0x33, 0x32, 2};
    // This test attaches before Doom startup, while the panel is clearing.
    while (!(lcd[LCD_STATUS] & LCD_IDLE))
        usleep(10000);
    if (!stream_attach(peer, 0x12345678))
        return EXIT_FAILURE;
    // Unpaced DEMO1 can render faster than SPI. Select Ethernet only
    // after the header bank so every draw reaches the wire checker.
    lcd[LCD_CONFIG] = (28u << 16) | 1u;
#endif
    doomgeneric_benchmark_wad = __doom_wad_start;
    doomgeneric_benchmark_wad_size =
        (uintptr_t)__doom_wad_end - (uintptr_t)__doom_wad_start;
    char *args[] = {"doomgeneric", "-iwad",  "doom1.wad", "-timedemo", "demo1",
                    "-nosound",    "-nodeh", "-mb",       "6",         NULL};
    doomgeneric_Create(sizeof(args) / sizeof(args[0]) - 1, args);

#ifdef ARTY_STREAM
    // One identical warm-up frame in both runs. Sample the debounced pin
    // outside the loop. The test link never feeds live input to DEMO1.
    bool idle = rd32_buttons_flush().held & 1;
    if (idle)
        stream_detach();
#endif

    // Create draws tic one. Stop before Doom reports demo completion
    // through I_Error, exactly as in the bare DEMO1 benchmark.
    for (unsigned frame = 1;; ++frame)
    {
        if (gameepisode != 1 || gamemap != 5 || gamestate != GS_LEVEL ||
            !demoplayback || gametic != (int)frame)
            return EXIT_FAILURE;
        if (frame == 5026)
        {
#ifdef ARTY_STREAM
            // The final fence precedes PRESENT. Drain the two TX slots
            // before the simulator stops at the shell prompt.
            usleep(10000);
            if (lcd[LCD_FRAMES] != (idle ? 1 : frame))
                return EXIT_FAILURE;
#endif
            return EXIT_SUCCESS;
        }
        elapsed_ms = frame * 1000 / TICRATE;
        doomgeneric_Tick();
    }
}
