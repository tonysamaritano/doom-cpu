#include <stdint.h>
#include <string.h>

#include "nuttx_test.h"

enum
{
    GUARD = 4,
    MAX_LENGTH = 21,
    CAPACITY = GUARD + 3 + 2 * MAX_LENGTH + 1 + GUARD
};

static _Alignas(4) char source[CAPACITY], other[CAPACITY], output[CAPACITY];

static int sign(int value)
{
    return (value > 0) - (value < 0);
}

static void search(const char *s, unsigned n)
{
    CHECK(strlen(s) == n);
    // Search for the terminator, repeated bytes and an absent byte.
    static const uint8_t keys[] = {0,    1,    2,    'a',  'z',
                                   0x7f, 0x80, 0x81, 0xfe, 0xff};
    for (unsigned k = 0; k < sizeof(keys); ++k)
    {
        const char *first = NULL, *last = NULL;
        for (unsigned i = 0; i <= n; ++i)
            if ((uint8_t)s[i] == keys[k])
            {
                if (!first)
                    first = s + i;
                last = s + i;
            }
        CHECK(strchr(s, keys[k]) == first);
        CHECK(strrchr(s, keys[k]) == last);
    }
}

static void compare(const char *s, char *t, unsigned n)
{
    // Equal strings have different bytes beyond the terminator.
    for (unsigned i = 0; i <= n; ++i)
        t[i] = s[i];
    t[n + 1] = 0x33;
    for (unsigned i = 0; i <= n; ++i)
    {
        if (i < n)
            t[i] ^= 0x80;
        int order = sign((uint8_t)s[i] - (uint8_t)t[i]);
        CHECK(sign(strcmp(s, t)) == order);
        CHECK(sign(strcmp(t, s)) == -order);
        CHECK(strncmp(s, t, i) == 0);
        CHECK(sign(strncmp(s, t, i + 1)) == order);
        CHECK(sign(strncmp(s, t, n + 9)) == order);
        t[i] = s[i];
    }
}

static void verify(const char *s, unsigned dst, unsigned n, unsigned written)
{
    for (unsigned i = 0; i < CAPACITY; ++i)
    {
        char want = 0x55;
        if (i >= dst && i < dst + written)
            want = i - dst < n ? s[i - dst] : 0;
        CHECK(output[i] == want);
    }
}

static void copy(const char *s, unsigned dst, unsigned n)
{
    char *t = output + dst;
    for (unsigned i = 0; i < CAPACITY; ++i)
        output[i] = 0x55;
    CHECK(strcpy(t, s) == t);
    verify(s, dst, n, n + 1);
    char doubled[2 * MAX_LENGTH];
    for (unsigned i = 0; i < n; ++i)
        doubled[i] = doubled[n + i] = s[i];
    CHECK(strcat(t, s) == t);
    verify(doubled, dst, 2 * n, 2 * n + 1);

    // Truncation, exact length without a terminator, and zero padding.
    const unsigned bounds[] = {n ? n - 1 : 0, n, n + 1, n + 6};
    for (unsigned i = 0; i < sizeof(bounds) / sizeof(bounds[0]); ++i)
    {
        for (unsigned j = 0; j < CAPACITY; ++j)
            output[j] = 0x55;
        CHECK(strncpy(t, s, bounds[i]) == t);
        verify(s, dst, n, bounds[i]);
    }
}

void __wrap_nx_start(void)
{
    // High bytes and 0x01 exercise word-at-a-time zero detection.
    static const uint8_t patterns[][4] = {{1, 0x80, 0x81, 0xff},
                                          {0x80, 0x80, 0x80, 0x80},
                                          {1, 1, 1, 1},
                                          {'a', 0x7f, 0xfe, 'z'}};
    for (unsigned k = 0; k < sizeof(patterns) / sizeof(patterns[0]); ++k)
        for (unsigned src = GUARD; src < GUARD + 4; ++src)
            for (unsigned n = 0; n <= MAX_LENGTH; ++n)
            {
                char *s = source + src;
                for (unsigned i = 0; i < n; ++i)
                    s[i] = patterns[k][i % 4];
                s[n] = 0;
                s[n + 1] = 0x5a;
                search(s, n);
                for (unsigned dst = GUARD; dst < GUARD + 4; ++dst)
                {
                    compare(s, other + dst, n);
                    copy(s, dst, n);
                }
            }
    up_puts("OK\n");
    for (;;)
    {
    }
}
