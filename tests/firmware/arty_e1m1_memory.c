#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static bool check(unsigned src, unsigned dst, unsigned count)
{
    _Alignas(4) uint8_t input[24], output[24];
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
    for (unsigned src = 0; src < 4; ++src)
        for (unsigned dst = 4; dst < 8; ++dst)
            for (unsigned count = 0; count < 12; ++count)
                if (!check(src, dst, count))
                {
                    puts("Memory failed");
                    return;
                }
    puts("Memory OK");
}
