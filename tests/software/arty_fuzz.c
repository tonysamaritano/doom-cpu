/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "arty_fuzz.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum
{
    pitch = 320,
    height = 200,
    period = 50,
    row = 6 * 256
};
_Static_assert(pitch == TEXEL_PIPELINE_V1_STRIDE &&
                   height == TEXEL_PIPELINE_V1_HEIGHT,
               "Unexpected framebuffer geometry");

// The full-detail offsets in DoomGeneric's r_draw.c, in rows.
static const char directions[] = "+-+-++-++-"
                                 "+++-+++---"
                                 "-+--++++-+"
                                 "-++--++---"
                                 "-++++-++-+";
_Static_assert(sizeof(directions) == period + 1, "Unexpected fuzz period");
static int offsets[period];
uint8_t arty_fuzz_row[256];
static uint8_t actual[pitch * height], expected[pitch * height];
static uint8_t reference_row[256];

struct view
{
    int left, top, width, rows;
};

static unsigned draw(struct view v, int x, int low, int high, unsigned phase)
{
    int lo = low, hi = high;
    arty_clip_fuzz(&lo, &hi, v.rows);
    int first = low < 1 ? 1 : low;
    int last = high > v.rows - 2 ? v.rows - 2 : high;
    if (lo != first || hi != last)
    {
        fprintf(stderr, "Clipped %d..%d to %d..%d in %d rows\n", low, high, lo,
                hi, v.rows);
        exit(1);
    }

    // Read each neighbor from the current image, including the pixel just
    // written when the offset points upward. Empty columns keep their phase.
    int column = v.top * pitch + v.left + x;
    unsigned next = phase;
    for (int y = first; y <= last; ++y)
    {
        int index = column + y * pitch;
        expected[index] = reference_row[expected[index + offsets[next]]];
        next = (next + 1) % period;
    }
    unsigned result = phase;
    if (hi >= lo)
        result = arty_draw_fuzz(actual + column + lo * pitch,
                                (unsigned)(hi - lo), offsets, period, phase);
    if (result != next || memcmp(expected, actual, sizeof(actual)))
    {
        fprintf(stderr,
                "Fuzz at x=%d y=%d..%d in %d rows, phase %u returned %u, "
                "expected %u\n",
                x, low, high, v.rows, phase, result, next);
        exit(1);
    }
    return result;
}

static void reload(const uint8_t *maps)
{
    memcpy(reference_row, maps + row, sizeof(reference_row));
    arty_init_fuzz(maps);
    if (memcmp(arty_fuzz_row, reference_row, sizeof(reference_row)))
    {
        fputs("Fuzz map did not refresh row six\n", stderr);
        exit(1);
    }
    // Phase zero looks down. Follow it with a run that feeds its earlier
    // output back through the new map and wraps around the phase table.
    const struct view screen = {0, 0, pitch, height};
    actual[2 * pitch] = expected[2 * pitch] = 91;
    draw(screen, 0, 1, height - 2, 0);
}

int main(void)
{
    static const struct view views[] = {
        {0, 0, pitch, height}, {0, 0, pitch, 168}, {32, 20, 256, 128},
        {158, 83, 4, 3},       {0, 0, 1, 2},       {0, 0, 1, 1}};
    static uint8_t maps[34 * 256], replacement[sizeof(maps)];
    for (unsigned i = 0; i < period; ++i)
        offsets[i] = directions[i] == '+' ? pitch : -pitch;
    for (unsigned i = 0; i < sizeof(maps); ++i)
    {
        maps[i] = (uint8_t)(151 * i + 13 * (i >> 8) + 29);
        replacement[i] = maps[i] ^ 0xef;
    }
    uint32_t seed = 1729;
    for (unsigned i = 0; i < sizeof(actual); ++i)
    {
        seed = seed * 1664525u + 1013904223u;
        actual[i] = expected[i] = (uint8_t)(seed >> 24);
    }
    reload(maps);
    for (unsigned i = 0; i < sizeof(views) / sizeof(views[0]); ++i)
    {
        struct view v = views[i];
        for (unsigned phase = 0; phase < period; ++phase)
        {
            unsigned carried = phase;
            for (int y = 0; y < v.rows; ++y)
            {
                // Both clipped borders, every length, singletons and empty
                // ranges. Compare the whole image to catch stray stores.
                draw(v, 0, 0, y, phase);
                draw(v, v.width - 1, y, v.rows - 1, phase);
                draw(v, y % v.width, y, y, phase);
                draw(v, 0, y, y - 1, phase);
                // Carry state across neighboring and repeated columns.
                carried = draw(v, (y / 2) % v.width, 0, y, carried);
            }
        }
    }
    maps[row + 91] ^= 0xff;
    reload(maps);
    reload(replacement);
    return 0;
}
