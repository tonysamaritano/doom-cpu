#include <stdint.h>
#include <string.h>

#include "nuttx_test.h"

enum
{
    GUARD = 4,
    MAX_SIZE = 64,
    CAPACITY = GUARD + 3 + MAX_SIZE + GUARD
};

static _Alignas(4) uint8_t input[CAPACITY], output[CAPACITY];

static void exercise(unsigned src, unsigned dst, unsigned n)
{
    uint8_t *from = input + src;
    uint8_t *to = output + dst;
    for (unsigned i = 0; i < CAPACITY; ++i)
    {
        input[i] = i + 1;
        output[i] = 0xa5;
    }

    CHECK(memcpy(to, from, n) == to);
    for (unsigned i = 0; i < CAPACITY; ++i)
        CHECK(output[i] ==
              (i >= dst && i < dst + n ? i - dst + src + 1 : 0xa5));

    // Neither the adjacent guards nor signed char ordering may affect memcmp.
    CHECK(memcmp(from, to, n) == 0);
    if (n)
    {
        to[n - 1] = 0xff;
        CHECK(memcmp(from, to, n) < 0);
        CHECK(memcmp(to, from, n) > 0);
        CHECK(memcmp(from, to, n - 1) == 0);
        to[0] = 0;
        CHECK(memcmp(from, to, n) > 0);
    }

    // Bit 8 must not leak into the low bit of the next byte in a word fill.
    static const int values[] = {0, -1, 0x1c6, 0x42};
    int value = values[src - GUARD];
    for (unsigned i = 0; i < n; ++i)
        to[i] = 0xa5;
    CHECK(memset(to, value, n) == to);
    for (unsigned i = 0; i < CAPACITY; ++i)
    {
        CHECK(input[i] == i + 1);
        CHECK(output[i] == (i >= dst && i < dst + n ? (uint8_t)value : 0xa5));
    }
}

void __wrap_nx_start(void)
{
    for (unsigned src = GUARD; src < GUARD + 4; ++src)
        for (unsigned dst = GUARD; dst < GUARD + 4; ++dst)
            for (unsigned n = 0; n <= MAX_SIZE; ++n)
                exercise(src, dst, n);
    up_puts("OK\n");
    for (;;)
    {
    }
}
