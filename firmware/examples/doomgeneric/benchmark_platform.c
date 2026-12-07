/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "d_loop.h"
#include "doomdef.h"
#include "doomgeneric.h"
#include "doomstat.h"
#include "i_video.h"

#include <string.h>

#ifdef DOOMGENERIC_BENCH_NATIVE
#include <stdio.h>
static const char *capture_directory;
static char *capture_path;
static size_t capture_path_size;
#else
extern const uint8_t __doom_wad_start[], __doom_wad_end[];
void benchmark_frame_ready(void);
_Noreturn void benchmark_complete(void);
_Noreturn void benchmark_failed(void);
#endif

enum
{
    frame_count = 40,
};

_Static_assert(SCREENWIDTH == 320 && SCREENHEIGHT == 200,
               "the indexed benchmark requires 320 by 200 pixels");

#ifndef DOOMGENERIC_BENCH_NATIVE
__attribute__((section(".bss.doom_framebuffer"), aligned(4)))
#endif
uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];

const uint8_t *doomgeneric_benchmark_wad;
size_t doomgeneric_benchmark_wad_size;

static unsigned captured_frames;
static uint32_t clock_ms = 1;

static _Noreturn void fail(const char *message)
{
#ifdef DOOMGENERIC_BENCH_NATIVE
    fprintf(stderr, "%s\n", message);
    exit(1);
#else
    (void)message;
    benchmark_failed();
#endif
}

#ifdef DOOMGENERIC_BENCH_NATIVE
static void capture_frame(void)
{
    snprintf(capture_path, capture_path_size, "%s/frame-%u.idx",
             capture_directory, captured_frames);
    FILE *capture = fopen(capture_path, "wb");
    if (!capture)
        fail("Cannot open the indexed frame output");
    const size_t size =
        fwrite(doom_framebuffer, 1, sizeof(doom_framebuffer), capture);
    if (fclose(capture) != 0 || size != sizeof(doom_framebuffer))
        fail("Cannot write the indexed frame output");
}

static uint8_t *load_wad(const char *path)
{
    FILE *wad = fopen(path, "rb");
    if (!wad || fseek(wad, 0, SEEK_END) != 0)
        fail("Cannot open or seek the benchmark WAD");
    const long length = ftell(wad);
    if (length <= 0 || fseek(wad, 0, SEEK_SET) != 0)
        fail("Cannot determine the benchmark WAD length");

    doomgeneric_benchmark_wad_size = (size_t)length;
    uint8_t *data = malloc(doomgeneric_benchmark_wad_size);
    if (!data)
        fail("Cannot allocate the benchmark WAD");
    const size_t read = fread(data, 1, doomgeneric_benchmark_wad_size, wad);
    if (fclose(wad) != 0 || read != doomgeneric_benchmark_wad_size)
        fail("Cannot read the benchmark WAD");
    return data;
}
#endif

void DG_Init(void)
{
}

void DG_DrawFrame(void)
{
    if (gamestate != GS_LEVEL || !demoplayback ||
        captured_frames >= frame_count || gametic != (int)captured_frames + 1)
        fail("Expected one indexed gameplay frame for each DEMO1 tic");

    ++captured_frames;
#ifdef DOOMGENERIC_BENCH_NATIVE
    capture_frame();
#else
    benchmark_frame_ready();
#endif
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

static void run_demo(void)
{
    char *arguments[] = {"doomgeneric", "-iwad",    "doom1.wad", "-timedemo",
                         "demo1",       "-nosound", "-nodeh",    "-mb",
                         "6",           NULL};
    doomgeneric_Create(sizeof(arguments) / sizeof(arguments[0]) - 1, arguments);
    if (captured_frames != 1)
        fail("DoomGeneric startup must draw the first DEMO1 tic");

    while (captured_frames < frame_count)
    {
        const unsigned previous = captured_frames;
        clock_ms = 1 + previous * 1000 / TICRATE;
        doomgeneric_Tick();
        if (captured_frames != previous + 1)
            fail("DoomGeneric did not draw one frame for the next tic");
    }
}

#ifdef DOOMGENERIC_BENCH_NATIVE
int main(int argc, char **argv)
{
    if (argc != 3)
        fail("Usage: doomgeneric_index_reference WAD CAPTURE_DIR");
    capture_directory = argv[2];
    capture_path_size = strlen(capture_directory) + sizeof("/frame-40.idx");
    capture_path = malloc(capture_path_size);
    if (!capture_path)
        fail("Cannot allocate the frame output path");
    uint8_t *wad = load_wad(argv[1]);
    doomgeneric_benchmark_wad = wad;
    run_demo();
    free(wad);
    free(capture_path);
    return 0;
}
#else
void main(void)
{
    doomgeneric_benchmark_wad = __doom_wad_start;
    doomgeneric_benchmark_wad_size =
        (uintptr_t)__doom_wad_end - (uintptr_t)__doom_wad_start;
    run_demo();
    benchmark_complete();
}
#endif
