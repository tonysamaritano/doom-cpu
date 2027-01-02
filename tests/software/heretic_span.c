/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "span.h"
#include <stdio.h>

// Compare the TP1 address generator with Heretic's two 16.16 accumulators.
static int check(uint32_t u, uint32_t v, uint32_t du, uint32_t dv,
                 unsigned width)
{
    uint32_t x = raven_coord(u), y = raven_coord(v);
    uint32_t dx = raven_coord(du), dy = raven_coord(dv);
    uint32_t step = raven_step(dx, dy);
    for (unsigned left = width; left;)
    {
        unsigned n = raven_run(x, y, dx, dy, step, left);
        if (!n || n > left)
            return 1;
        uint32_t pos = raven_pack(x, y);
        for (unsigned i = 0; i < n; ++i)
        {
            unsigned actual = ((pos >> 4) & 0xfc0) | (pos >> 26);
            unsigned expected = ((v >> 10) & 0xfc0) | ((u >> 16) & 63);
            if (actual != expected)
            {
                fprintf(stderr, "pixel %u, got %u expected %u\n",
                        width - left + i, actual, expected);
                return 1;
            }
            pos += step;
            u += du;
            v += dv;
        }
        left -= n;
        x += n * dx;
        y += n * dy;
    }
    return 0;
}

int main(void)
{
    // A lost fractional bit, a carry from V into U, and a negative step.
    if (check(65535, 0, 1, 0, 320) || check(65472, 4194240, 0, 64, 2) ||
        check(0, 0, -1u, -65537u, 320))
        return 1;
    // Avoid needlessly breaking up exact, axis-aligned spans.
    if (raven_run(0, 0, raven_coord(65536), 0,
                  raven_step(raven_coord(65536), 0), 320) != 320)
        return 1;

    uint32_t state = 41;
    for (unsigned i = 0; i < 10000; ++i)
    {
        uint32_t sample[4];
        for (unsigned j = 0; j < 4; ++j)
        {
            state = state * 1664525u + 1013904223u;
            sample[j] = state;
        }
        if (check(sample[0], sample[1], sample[2], sample[3], 1 + i % 320))
            return 1;
    }
    return 0;
}
