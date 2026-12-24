#include "arty_samples.h"

#include <stdint.h>
#include <stdio.h>
#include <string.h>

int main(void)
{
    enum
    {
        unit = 1 << 16,
        width = 128,
        guard = 4
    };
    static const struct
    {
        const char *name;
        unsigned count;
        uint32_t position, step;
    } cases[] = {
        {"more than a full turn", 173, 121 * unit, unit},
        {"single sample in a reused slot", 0, 83 * unit, unit / 2},
        {"zero step", 19, 37 * unit, 0},
        {"only the last sample advances", 8, 12 * unit, unit / 8},
        {"fractional wrap", 9, 126 * unit + unit / 2, unit / 2},
        {"32-bit phase overflow", 6, 0xffffc000u, unit / 4},
        {"exact unit step", 5, 125 * unit, unit},
        {"one byte past the wrap", 3, 125 * unit, unit},
        {"exactly 128 samples", 127, 11 * unit, unit},
        {"fractional repeats", 103, 7 * unit + 123, 9876},
        {"step just over one skips a byte", 2, 7 * unit - 1, unit + 1},
        {"sparse wrap", 6, 121 * unit, 3 * unit},
    };

    // Reuse the same slot, changing every source byte on each call. A missing
    // sample leaves a stale value and an extra copy overwrites one.
    uint8_t source[width], slot[width + 2 * guard], expected[sizeof(slot)];
    memset(slot, 0xff, sizeof(slot));
    memset(expected, 0xff, sizeof(expected));
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
    {
        for (unsigned x = 0; x < width; ++x)
            source[x] = (uint8_t)(x + i + 1);

        // The renderer passes the last ordinal, including sample zero.
        uint32_t position = cases[i].position;
        for (unsigned n = 0; n <= cases[i].count; ++n)
        {
            unsigned x = (position >> 16) & 127;
            expected[guard + x] = source[x];
            position += cases[i].step;
        }
        arty_copy_samples(slot + guard, source, cases[i].count,
                          cases[i].position, cases[i].step);
        for (size_t j = 0; j < sizeof(slot); ++j)
            if (slot[j] != expected[j])
            {
                fprintf(stderr, "%s at offset %d got %u, expected %u\n",
                        cases[i].name, (int)j - guard, (unsigned)slot[j],
                        (unsigned)expected[j]);
                return 1;
            }
    }
    return 0;
}
