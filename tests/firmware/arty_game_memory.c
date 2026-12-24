#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static bool check(unsigned src, unsigned dst, unsigned count)
{
    _Alignas(4) uint8_t input[52], output[52];
    for (unsigned i = 0; i < sizeof(input); ++i)
    {
        input[i] = i + 1;
        output[i] = 0xa5;
    }
    if (memcpy(output + dst, input + src, count) != output + dst)
        return false;
    for (unsigned i = 0; i < sizeof(output); ++i)
    {
        unsigned expected =
            i >= dst && i < dst + count ? i - dst + src + 1 : 0xa5;
        if (output[i] != expected || input[i] != i + 1)
            return false;
    }

    /* Include zero, negative and wider-than-byte fill values. */
    const int values[] = {0, -1, 0x1c7, 0x42};
    int value = values[src];
    if (memset(output + dst, value, count) != output + dst)
        return false;
    for (unsigned i = 0; i < sizeof(output); ++i)
    {
        uint8_t expected = i >= dst && i < dst + count ? (uint8_t)value : 0xa5;
        if (output[i] != expected)
            return false;
    }
    return true;
}

void main(void)
{
    /* Cover short tails and the one- and two-block boundaries after
     * peeling up to three bytes to reach a word-aligned pair. */
    static const uint8_t sizes[] = {0,  1,  2,  3,  4,  5,  6,  7,
                                    8,  9,  10, 11, 15, 16, 17, 18,
                                    19, 31, 32, 33, 34, 35, 39, 40};
    for (unsigned src = 0; src < 4; ++src)
        for (unsigned dst = 4; dst < 8; ++dst)
            for (unsigned i = 0; i < sizeof(sizes); ++i)
                if (!check(src, dst, sizes[i]))
                {
                    puts("Memory failed");
                    return;
                }
    puts("Memory OK");
}
