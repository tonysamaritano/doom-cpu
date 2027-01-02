/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once
#include <stdint.h>

// Move the six whole bits of a wrapping 16.16 coordinate to bits 31..26.
// Keep the full fraction while predicting the packed 6.10 TP1 samples.
static inline uint32_t raven_coord(uint32_t x)
{
    return x << 10;
}

static inline uint32_t raven_pack(uint32_t x, uint32_t y)
{
    return (x & 0xffff0000u) | (y >> 16);
}

// Round the steps to the nearest 6.10 value. A negative Y step usually
// carries into X in the packed adder. Compensate in the estimate only.
static inline uint32_t raven_step(uint32_t dx, uint32_t dy)
{
    uint32_t y = dy + 0x8000u;
    return raven_pack(dx + 0x8000u - ((y >> 31) << 16), y);
}

// TP1 adds one packed word. Heretic adds two independent coordinates.
// Stop before the first different texel and restart there at full precision.
static inline unsigned raven_run(uint32_t x, uint32_t y, uint32_t dx,
                                 uint32_t dy, uint32_t step, unsigned length)
{
    uint32_t pos = raven_pack(x, y);
    for (unsigned i = 1; i < length; ++i)
    {
        x += dx;
        y += dy;
        pos += step;
        if (((x ^ pos) | (y ^ (pos << 16))) >> 26)
            return i;
    }
    return length;
}
