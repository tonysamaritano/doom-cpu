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
        stride = width + 4
    };
    _Static_assert(sizeof(struct arty_sample_slot) == stride &&
                       _Alignof(struct arty_sample_slot) >= 4,
                   "DEMO1 sample slots must hold 132 aligned bytes");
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
        {"just below one at wrap", 6, 126 * unit, unit - 1},
        {"exact unit step", 5, 125 * unit, unit},
        {"just above one at wrap", 6, 127 * unit - 1, unit + 1},
        {"one byte past the wrap", 3, 125 * unit, unit},
        {"exactly 128 samples", 127, 11 * unit, unit},
        {"fractional repeats", 103, 7 * unit + 123, 9876},
        {"step just over one skips a byte", 2, 7 * unit - 1, unit + 1},
        {"sparse wrap", 6, 121 * unit, 3 * unit},
        {"just below four", 32, 4 * unit, 4 * unit - 1},
        {"exact four", 32, 4 * unit, 4 * unit},
        {"just above four", 32, 4 * unit - 1, 4 * unit + 1},
    };

    // Reuse the middle slot at each alignment. Compare its padding and
    // neighbors too, so even a full-turn copy cannot cross a slot boundary.
    struct arty_sample_slot slots[3];
    _Alignas(4) uint8_t input[width + 3];
    uint8_t expected[sizeof(slots)];
    memset(slots, 0xff, sizeof(slots));
    memset(expected, 0xff, sizeof(expected));
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
        for (unsigned offset = 0; offset < 4; ++offset)
        {
            uint8_t *source = input + offset;
            uint8_t *slot = arty_sample_data(&slots[1], source);
            if (slot != slots[1].bytes + offset)
            {
                fprintf(stderr, "Wrong slot for source offset %u\n", offset);
                return 1;
            }
            // Each candidate byte differs from the previous contents.
            for (unsigned x = 0; x < width; ++x)
                source[x] = (uint8_t)(x + 6 * i + 2 * offset + 1);

            // The renderer passes the last ordinal, including sample zero.
            uint32_t position = cases[i].position;
            for (unsigned n = 0; n <= cases[i].count; ++n)
            {
                unsigned x = (position >> 16) & 127;
                expected[stride + offset + x] = source[x];
                position += cases[i].step;
            }
            arty_copy_samples(slot, source, cases[i].count, cases[i].position,
                              cases[i].step);
            const uint8_t *actual = (const uint8_t *)&slots;
            for (size_t j = 0; j < sizeof(slots); ++j)
                if (actual[j] != expected[j])
                {
                    fprintf(stderr,
                            "%s, shift %u at offset %d got %u, expected %u\n",
                            cases[i].name, offset, (int)j - stride,
                            (unsigned)actual[j], (unsigned)expected[j]);
                    return 1;
                }
        }
    // A short wall must erase the previous occupant of a reused slot.
    // Poison the unread tail and both guards independently.
    uint8_t wall[width + 1], guarded[width + 2];
    memset(wall, 0x71, sizeof(wall));
    for (unsigned height = 0; height <= width + 1; ++height)
    {
        memset(guarded, 0xe3, sizeof(guarded));
        arty_copy_wall(guarded + 1, wall, height);
        if (guarded[0] != 0xe3 || guarded[width + 1] != 0xe3)
            return 1;
        for (unsigned j = 0; j < width; ++j)
            if (guarded[j + 1] != (j < height ? 0x71 : 0))
            {
                fprintf(stderr, "wrong wall byte %u for height %u\n", j,
                        height);
                return 1;
            }
    }
    return 0;
}
