/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Render the first gameplay tic of E1M1 using the indexed video backend. */
#include "d_loop.h"
#include "doomdef.h"
#include "doomgeneric.h"
#include "doomstat.h"
#include "i_video.h"

#include <stdint.h>
#include <string.h>

#ifdef DOOMGENERIC_BENCH_NATIVE
#include <stdio.h>
#include <stdlib.h>
uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];
#else
#include "../arty-game-boot/readback.h"
#ifdef TP1_BASE
#include "doom_tp1.h"
#endif
extern const uint8_t __doom_wad_start[], __doom_wad_end[];
extern uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];

_Static_assert(sizeof(doom_framebuffer) <= GRAPHICS_SIZE,
               "the index buffer must fit in graphics SRAM");
#endif

_Static_assert(SCREENWIDTH == 320 && SCREENHEIGHT == 200,
               "Arty readback requires a 320 by 200 index buffer");

const uint8_t *doomgeneric_benchmark_wad;
size_t doomgeneric_benchmark_wad_size;

static uint32_t clock_ms = 1;
static unsigned frames;

void DG_Init(void)
{
}

void DG_DrawFrame(void)
{
    ++frames;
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

static int render(void)
{
    char *arguments[] = {
        "doomgeneric", "-iwad",    "doom1.wad", "-warp", "1", "1", "-skill",
        "3",           "-nosound", "-nodeh",    "-mb",   "6", NULL};
    /* On-chip RAM survives reset. Keep the initial contents deterministic. */
    memset(doom_framebuffer, 0, sizeof(doom_framebuffer));
    singletics = true;
    doomgeneric_Create(sizeof(arguments) / sizeof(arguments[0]) - 1, arguments);
#ifdef TP1_BASE
    tp_fence();
#endif
    return frames == 1 && gametic == 1 && gamestate == GS_LEVEL &&
           gameepisode == 1 && gamemap == 1 && !demoplayback;
}

#ifdef DOOMGENERIC_BENCH_NATIVE
int main(int argc, char **argv)
{
    if (argc != 3)
    {
        fprintf(stderr, "Usage: doomgeneric_e1m1_reference WAD FRAME.idx\n");
        return 1;
    }
    FILE *input = fopen(argv[1], "rb");
    if (!input || fseek(input, 0, SEEK_END))
        return 1;
    long size = ftell(input);
    if (size <= 0 || fseek(input, 0, SEEK_SET))
        return 1;
    uint8_t *wad = malloc(size);
    if (!wad || fread(wad, 1, size, input) != (size_t)size || fclose(input))
        return 1;
    doomgeneric_benchmark_wad = wad;
    doomgeneric_benchmark_wad_size = size;
    if (!render())
    {
        fprintf(stderr, "Expected one E1M1 gameplay tic\n");
        return 1;
    }
    FILE *output = fopen(argv[2], "wb");
    if (!output)
        return 1;
    const size_t written =
        fwrite(doom_framebuffer, 1, sizeof(doom_framebuffer), output);
    free(wad);
    return fclose(output) || written != sizeof(doom_framebuffer);
}
#else
_Noreturn void benchmark_failed(void)
{
    send_line("FAIL");
    for (;;)
        if (receive_byte() == '?')
            send_line("FAIL");
}

void main(void)
{
    doomgeneric_benchmark_wad = __doom_wad_start;
    doomgeneric_benchmark_wad_size =
        (uintptr_t)__doom_wad_end - (uintptr_t)__doom_wad_start;
    if (!render())
        benchmark_failed();
    serve_frame("E1M1", doom_framebuffer);
}
#endif
