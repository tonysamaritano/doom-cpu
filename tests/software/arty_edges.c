#include "arty_edges.h"

#include <stdint.h>
#include <stdio.h>
#include <string.h>

enum
{
    width = 320,
    bytes = 644,
    guard = 4
};

static _Alignas(4) uint8_t slot[bytes + 2 * guard];
static uint8_t expected[sizeof(slot)];

static int check_edge(unsigned offset, unsigned minx, unsigned maxx)
{
    // Every source byte differs from the reused slot, even in the word
    // containing both top[319] and bottom[0].
    _Alignas(4) uint8_t source[bytes];
    for (unsigned i = 0; i < bytes; ++i)
        source[i] = (uint8_t)(slot[guard + i] + 2 * i + 1);

    // Mark each requested column's word independently of the copy bounds.
    for (unsigned x = minx; x <= maxx; ++x)
    {
        unsigned word = (offset + x) & ~3u;
        memcpy(expected + guard + word, source + word, 4);
    }
    arty_copy_edge(slot + guard, source, offset, minx, maxx);
    for (size_t i = 0; i < sizeof(slot); ++i)
        if (slot[i] != expected[i])
        {
            fprintf(stderr,
                    "Edge %u columns %u..%u at byte %d got %u, expected %u\n",
                    offset, minx, maxx, (int)i - guard, (unsigned)slot[i],
                    (unsigned)expected[i]);
            return 1;
        }
    return 0;
}

int main(void)
{
    memset(slot, 0xa5, sizeof(slot));
    memcpy(expected, slot, sizeof(slot));
    for (unsigned minx = 0; minx < width; ++minx)
        for (unsigned maxx = minx; maxx < width; ++maxx)
            if (check_edge(1, minx, maxx) || check_edge(323, minx, maxx))
                return 1;
    return 0;
}
