#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

/* The test target renames memcpy and memset to call the DEMO1 firmware
 * implementations without replacing the host runtime's own functions. */
enum
{
    guard = 8,
    offsets = 8,
    flat = 4096,
    capacity = guard + offsets + flat + guard
};

static int check(size_t count)
{
    _Alignas(8) uint8_t input[capacity], output[capacity];
    uint8_t original[capacity], expected[capacity];
    for (size_t i = 0; i < capacity; ++i)
    {
        input[i] = original[i] = (uint8_t)(73 * i + (i >> 5) + 81);
        output[i] = expected[i] = (uint8_t)(0xa5 ^ i);
    }
    for (size_t dst = guard; dst < guard + offsets; ++dst)
    {
        for (size_t src = guard; src < guard + offsets; ++src)
        {
            /* Every requested byte must change, including the last one. */
            for (size_t i = 0; i < count; ++i)
            {
                expected[dst + i] = original[src + i];
                output[dst + i] = (uint8_t)~original[src + i];
            }
            if (memcpy(output + dst, input + src, count) != output + dst ||
                memcmp(output, expected, capacity) ||
                memcmp(input, original, capacity))
            {
                fprintf(stderr, "memcpy failed for src %zu dst %zu size %zu\n",
                        src - guard, dst - guard, count);
                return 1;
            }
        }
        static const int values[] = {INT_MIN, -257, -1,    0,      1,
                                     255,     256,  0x1c7, INT_MAX};
        for (size_t v = 0; v < sizeof(values) / sizeof(values[0]); ++v)
        {
            for (size_t i = 0; i < count; ++i)
            {
                expected[dst + i] = (uint8_t)values[v];
                output[dst + i] = (uint8_t)~values[v];
            }
            if (memset(output + dst, values[v], count) != output + dst ||
                memcmp(output, expected, capacity))
            {
                fprintf(stderr, "memset failed for dst %zu size %zu value %d\n",
                        dst - guard, count, values[v]);
                return 1;
            }
        }
    }
    return 0;
}

int main(void)
{
    for (size_t n = 0; n <= 260; ++n)
        if (check(n))
            return 1;
    return check(flat);
}
