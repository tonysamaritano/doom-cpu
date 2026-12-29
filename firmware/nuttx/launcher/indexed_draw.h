#pragma once
#include "indexed_frame.h"
#include "lettering.h"
#include <string.h>

static inline uint16_t rgb565(uint32_t c)
{
    return ((c >> 8) & 0xf800) | ((c >> 5) & 0x07e0) | ((c >> 3) & 31);
}

static inline void fill_rect(uint8_t *pixels, int x, int y, int w, int h,
                             uint8_t ink)
{
    for (int i = 0; i < h; i++)
        memset(pixels + (y + i) * FRAME_WIDTH + x, ink, w);
}

enum face
{
    CONSOLE_TEXT,
    METER_TEXT,
    FOUNDRY_TEXT
};

// The TFT stretches the 200-line raster. Large type uses ten rows.
// Foundry adds a pixel of weight without doubling the letter spacing.
static inline void draw_text(uint8_t *pixels, int x, int y, const char *s,
                             uint8_t ink, int scale, enum face face)
{
    static const uint8_t percent[7] = {25, 25, 2, 4, 8, 19, 19};
    int advance = face == METER_TEXT     ? 6 * scale
                  : face == FOUNDRY_TEXT ? 8
                                         : 5 * scale + 2;
    int height = scale == 2 ? 10 : 7;
    for (; *s && x + 5 * scale <= FRAME_WIDTH; ++s, x += advance)
    {
        unsigned c = (unsigned char)*s;
        if (c == ' ' || c >= sizeof(small) / sizeof(small[0]))
            continue;
        const uint8_t *bits =
            face == METER_TEXT && c == '%' ? percent : small[c];
        for (int row = 0; row < height; row++)
            for (int i = 0; i < 5; i++)
                if (bits[row * 7 / height] & (16 >> i))
                {
                    uint8_t *p =
                        pixels + (y + row) * FRAME_WIDTH + x + i * scale;
                    *p = ink;
                    if (scale == 2 || face == FOUNDRY_TEXT)
                        p[1] = ink;
                }
    }
}
