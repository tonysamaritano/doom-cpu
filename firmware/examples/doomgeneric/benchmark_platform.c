/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "d_loop.h"
#include "doomdef.h"
#include "doomgeneric.h"
#include "doomstat.h"
#include "i_video.h"

#include <stdint.h>
#include <string.h>

#ifdef DOOMGENERIC_BENCH_NATIVE
#include <stdio.h>
static const char *capture_directory;
static char *capture_path;
static size_t capture_path_size;
#ifdef ARTY_DEMO1
static FILE *hashes, *palettes;
extern byte native_palette[256 * 3];
#endif
#else
extern const uint8_t __doom_wad_start[], __doom_wad_end[];
#ifdef ARTY_DEMO1
#include "../arty-game-boot/readback.h"
#ifdef LCD_BASE
#include "../arty-game-boot/lcd.h"
void init_memory(void);
static uint32_t first_transfer;
static int local_play;
#endif
#ifdef TP1_BASE
#include "doom_tp1.h"
#endif
static int verify;
#else
void benchmark_frame_ready(void);
_Noreturn void benchmark_complete(void);
#endif
_Noreturn void benchmark_failed(void);
#endif

#ifdef ARTY_DEMO1
/* The pinned shareware DEMO1 has 5,026 commands. Reading the next byte
 * would make Doom report timedemo completion through I_Error. */
enum
{
    demo_tics = 5026,
};
static unsigned frame_count = demo_tics;
#if !defined(DOOMGENERIC_BENCH_NATIVE) && defined(TP1_BASE) &&                 \
    !defined(LCD_BASE)
/* One word per frame in DDR BSS. Leave the scratch stack to the game. */
static uint32_t frame_clocks[demo_tics];
#endif
#else
enum
{
    frame_count = 40,
};
#endif

_Static_assert(SCREENWIDTH == 320 && SCREENHEIGHT == 200,
               "the indexed benchmark requires 320 by 200 pixels");

#if defined(ARTY_DEMO1) && !defined(DOOMGENERIC_BENCH_NATIVE)
_Static_assert(SCREENWIDTH *SCREENHEIGHT <= GRAPHICS_SIZE,
               "DEMO1 requires a complete indexed graphics buffer");
extern _Alignas(4) uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];
#else
#ifndef DOOMGENERIC_BENCH_NATIVE
__attribute__((section(".bss.doom_framebuffer"), aligned(4)))
#endif
uint8_t doom_framebuffer[SCREENWIDTH * SCREENHEIGHT];
#endif

const uint8_t *doomgeneric_benchmark_wad;
size_t doomgeneric_benchmark_wad_size;

static unsigned captured_frames;
static uint32_t clock_ms = 1;

#ifdef ARTY_DEMO1
/* Match tools/arty/pixels.py. Read each group of four indices in a
 * single graphics SRAM transfer, without aliasing the byte buffer. */
static uint32_t frame_digest(void)
{
    uint32_t hash = 2166136261u;
    for (size_t i = 0; i < sizeof(doom_framebuffer); i += 4)
    {
        uint32_t word;
        __builtin_memcpy(&word, doom_framebuffer + i, sizeof(word));
#if __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
        word = __builtin_bswap32(word);
#endif
        hash = (hash ^ word) * 16777619u;
    }
    return hash;
}
#endif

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
#ifdef ARTY_DEMO1
    /* Independent of the guest's palette writes and bit packing. */
    uint8_t table[256 * 2];
    for (unsigned i = 0; i < 256; ++i)
    {
        const byte *rgb = native_palette + i * 3;
        unsigned color = (rgb[0] / 8 * 64 + rgb[1] / 4) * 32 + rgb[2] / 8;
        table[2 * i] = (uint8_t)color;
        table[2 * i + 1] = (uint8_t)(color >> 8);
    }
    if (fwrite(table, 1, sizeof(table), palettes) != sizeof(table))
        fail("Cannot write DEMO1 palette");
    uint32_t digest = frame_digest();
    for (unsigned shift = 0; shift < 32; shift += 8)
        if (fputc((digest >> shift) & 255, hashes) == EOF)
            fail("Cannot write DEMO1 hashes");
    if (captured_frames != 1 && captured_frames != 40 &&
        captured_frames != demo_tics)
        return;
#endif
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
#elif defined(ARTY_DEMO1)
#ifdef LCD_BASE
/* Doom selects a PLAYPAL bank at level start and again on damage,
 * pickups and power-ups. Only PRESENT makes the new colors visible. */
void I_SetPalette(byte *palette)
{
    for (unsigned i = 0; i < 256; ++i, palette += 3)
    {
        uint16_t rgb565 = ((palette[0] & 0xf8) << 8) |
                          ((palette[1] & 0xfc) << 3) | (palette[2] >> 3);
        lcd_set_color(i, rgb565);
    }
}
#endif

_Noreturn void benchmark_failed(void)
{
    send_line("FAIL");
    for (;;)
        if (receive_byte() == '?')
            send_line("FAIL");
}

static void benchmark_frame_ready(void)
{
#ifdef TP1_BASE
    tp_fence();
#endif
#ifdef LCD_BASE
    lcd_present();
    /* Time first displayed frame to last displayed frame. Interior
     * markers follow the copy so scanout can overlap the next tic. */
    if ((captured_frames == 1 || captured_frames == frame_count) &&
        lcd_wait() - first_transfer != captured_frames)
        benchmark_failed();
#endif
    send_byte('F');
    send_byte(captured_frames);
#if defined(TP1_BASE) && !defined(LCD_BASE)
    /* Sample while the UART shifts the marker. No host round trip and no
     * additional serial bytes until the last frame has finished. */
    if (!verify)
        frame_clocks[captured_frames - 1] = perf[0];
#endif
    send_byte(captured_frames >> 8);
    if (!verify)
        return;

    uint32_t digest = frame_digest();
    for (unsigned shift = 0; shift < 32; shift += 8)
        send_byte(digest >> shift);
    /* Keep this frame immutable until the host has checked it. */
    for (;;)
    {
        uint8_t command = receive_byte();
        if (command == '.')
            return;
        if (command != 'r')
            benchmark_failed();
        for (size_t i = 0; i < sizeof(doom_framebuffer); ++i)
            send_byte(doom_framebuffer[i]);
    }
}
#endif

void DG_Init(void)
{
}

void DG_DrawFrame(void)
{
#ifdef ARTY_DEMO1
    if (gameepisode != 1 || gamemap != 5)
        fail("Expected E1M5 during shareware DEMO1");
#endif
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
#ifdef LCD_BASE
        /* DG_DrawFrame has fenced TP1 and released the live framebuffer.
         * Never cut short a host verification or timing request. */
        if (local_play && (lcd[LCD_STATUS] & LCD_REPLAY))
            break;
#endif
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
    capture_path_size = strlen(capture_directory) + sizeof("/frame-5026.idx");
    capture_path = malloc(capture_path_size);
    if (!capture_path)
        fail("Cannot allocate the frame output path");
    uint8_t *wad = load_wad(argv[1]);
    doomgeneric_benchmark_wad = wad;
#ifdef ARTY_DEMO1
    snprintf(capture_path, capture_path_size, "%s/hashes.bin",
             capture_directory);
    hashes = fopen(capture_path, "wb");
    snprintf(capture_path, capture_path_size, "%s/palettes.bin",
             capture_directory);
    palettes = fopen(capture_path, "wb");
    if (!hashes || !palettes)
        fail("Cannot open DEMO1 reference outputs");
#endif
    run_demo();
#ifdef ARTY_DEMO1
    if (fclose(hashes) != 0 || fclose(palettes) != 0)
        fail("Cannot close DEMO1 reference outputs");
#endif
    free(wad);
    free(capture_path);
    return 0;
}
#else
#ifdef LCD_BASE
/* Preserve the final frame through the host's readback and final '?'.
 * A queued button request cannot change bytes mid-transaction. */
static void finish_lcd_benchmark(void)
{
    uint32_t clocks = perf[0];
    int read_back = 0;
    send_line("DONE");
    for (;;)
    {
        uint8_t command = receive_byte();
        readback_command(command, "DONE", doom_framebuffer, 0, 0, clocks);
        if (command == 'r')
            read_back = 1;
        if (command == '?' && read_back)
            return;
    }
}

static _Noreturn void play_lcd(unsigned config, int wait_for_press)
{
    config = (config & LCD_WINDOW_MASK) | LCD_FAST;
    for (;;)
    {
        if (wait_for_press)
            while (!(lcd[LCD_STATUS] & LCD_REPLAY))
                ;
        /* CONFIG acknowledges the request before restarting the engine.
         * A fresh press during initialization will still be pending. */
        lcd[LCD_CONFIG] = config;
        if (wait_for_press)
        {
            /* The game has returned. Restore .data and clear .bss, including
             * the allocator and TP1 slot keys. The caller's stack lives in
             * separate scratch SRAM. The WAD stays in the uploaded image. */
            init_memory();
            doomgeneric_benchmark_wad = __doom_wad_start;
            doomgeneric_benchmark_wad_size =
                (uintptr_t)__doom_wad_end - (uintptr_t)__doom_wad_start;
            memset(doom_framebuffer, 0, sizeof(doom_framebuffer));
        }

        /* The display counts completed transfers across all plays. */
        first_transfer = lcd_wait();
        local_play = 1;
        verify = 0;
        frame_count = demo_tics;
        captured_frames = 0;
        clock_ms = 1;
        send_line("PLAY");
        run_demo();
        if (lcd_wait() - first_transfer != captured_frames)
            benchmark_failed();
        if (captured_frames == demo_tics)
            send_line("DONE");
        wait_for_press = 1;
    }
}
#endif

void main(void)
{
    doomgeneric_benchmark_wad = __doom_wad_start;
    doomgeneric_benchmark_wad_size =
        (uintptr_t)__doom_wad_end - (uintptr_t)__doom_wad_start;
#ifdef ARTY_DEMO1
    memset(doom_framebuffer, 0, sizeof(doom_framebuffer));
    send_line("DEMO1");
    uint8_t mode = receive_byte();
#ifdef LCD_BASE
    /* Optional prefix packs the SPI speed above two scaling mode bits.
     * An unprefixed V/T request selects classic 4:3 at 32.5 MHz. */
    unsigned config = LCD_FAST;
    if (mode < 12)
    {
        config = mode;
        mode = receive_byte();
    }
    if (mode == 'P')
        play_lcd(config, 0);
    lcd[LCD_CONFIG] = config;
#endif
    if (mode != 'V' && mode != 'T')
        benchmark_failed();
    verify = mode == 'V';
    frame_count = receive_byte();
    frame_count |= (unsigned)receive_byte() << 8;
    if (!frame_count || frame_count > demo_tics)
        benchmark_failed();
#endif
    run_demo();
#ifdef ARTY_DEMO1
#ifdef LCD_BASE
    finish_lcd_benchmark();
    play_lcd(config, 1);
#elif defined(TP1_BASE)
    serve_frame_with_clocks("DONE", doom_framebuffer, verify ? 0 : frame_clocks,
                            frame_count);
#else
    serve_frame("DONE", doom_framebuffer);
#endif
#else
    benchmark_complete();
#endif
}
#endif
