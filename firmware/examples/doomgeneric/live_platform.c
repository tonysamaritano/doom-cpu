/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "d_loop.h"
#include "d_main.h"
#include "doomdef.h"
#include "doomgeneric.h"
#include "doomstat.h"
#include "i_video.h"

#include <stdint.h>

extern const uint8_t __doom_wad_start[], __doom_wad_end[];
void benchmark_frame_ready(void);

_Static_assert(SCREENWIDTH == 320 && SCREENHEIGHT == 200,
               "the indexed display requires 320 by 200 pixels");

__attribute__((section(".bss.doom_framebuffer"), aligned(4))) uint8_t
    doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];

const uint8_t *doomgeneric_benchmark_wad;
size_t doomgeneric_benchmark_wad_size;

static uint32_t clock_ms = 1;
static bool starting = true;

void DG_Init(void)
{
}

void DG_DrawFrame(void)
{
    if (starting)
    {
        if (gamestate != GS_LEVEL || !demoplayback)
        {
            // Advance from the initial title page directly to DEMO1.
            D_AdvanceDemo();
            return;
        }
        // Later transitions use the ordinary repeating attract sequence.
        starting = false;
    }
    benchmark_frame_ready();
}

void DG_SleepMs(uint32_t milliseconds)
{
    clock_ms += milliseconds;
}

uint32_t DG_GetTicksMs(void)
{
    return clock_ms;
}

int DG_GetKey(int *pressed, unsigned char *key)
{
    (void)pressed;
    (void)key;
    return 0;
}

void DG_SetWindowTitle(const char *title)
{
    (void)title;
}

void main(void)
{
    char *arguments[] = {"doomgeneric", "-iwad", "doom1.wad", "-nosound",
                         "-nodeh",      "-mb",   "6",         NULL};
    doomgeneric_benchmark_wad = __doom_wad_start;
    doomgeneric_benchmark_wad_size =
        (uintptr_t)__doom_wad_end - (uintptr_t)__doom_wad_start;
    doomgeneric_Create(sizeof(arguments) / sizeof(arguments[0]) - 1, arguments);
    // The host controls presentation. Step one game tic per rendered frame.
    singletics = true;
    uint32_t tick_fraction = 0;
    for (;;)
    {
        // Advance Doom's virtual clock by one 35 Hz interval per update.
        tick_fraction += 1000;
        clock_ms += tick_fraction / TICRATE;
        tick_fraction %= TICRATE;
        doomgeneric_Tick();
    }
}
