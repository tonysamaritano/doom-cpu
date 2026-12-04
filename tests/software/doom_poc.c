#include "doom_poc.h"

#include <stdio.h>

enum
{
    WIDTH = 4,
    HEIGHT = 6,
    STRIDE = 6
};

struct column_case
{
    const char *name;
    int x;
    int top;
    int bottom;
    uint32_t start;
    uint32_t step;
    unsigned texture_height;
    uint8_t expected_rows[HEIGHT];
};

static int check_column(const struct column_case *test)
{
    static const uint8_t texture[] = {11, 22, 33};
    uint8_t pixels[(HEIGHT + 2) * STRIDE] = {0};

    // Keep one guard row before and after the framebuffer.
    doom_poc_draw_column(pixels + STRIDE, WIDTH, HEIGHT, STRIDE, test->x,
                         test->top, test->bottom, texture, test->texture_height,
                         test->start, test->step);

    for (size_t i = 0; i < sizeof(pixels); ++i)
    {
        size_t row = i / STRIDE;
        int x = (int)(i % STRIDE);
        unsigned expected = 0;
        if (row > 0 && row <= HEIGHT && x == test->x)
        {
            expected = test->expected_rows[row - 1];
        }
        if (pixels[i] != expected)
        {
            fprintf(stderr, "%s at buffer byte %zu drew %u, expected %u\n",
                    test->name, i, (unsigned)pixels[i], expected);
            return 1;
        }
    }
    return 0;
}

int main(void)
{
    static const struct column_case cases[] = {
        {"fractional step and exclusive bottom",
         2,
         1,
         5,
         0x8000,
         0x8000,
         3,
         {0, 11, 22, 22, 33, 0}},
        {"wraps a two-row texture",
         1,
         0,
         6,
         0x10000,
         0x10000,
         2,
         {22, 11, 22, 11, 22, 11}},
        {"wraps a three-row texture",
         3,
         0,
         6,
         0x2c000,
         0x14000,
         3,
         {33, 22, 33, 11, 22, 11}},
        {"clips both ends and preserves phase",
         0,
         -2,
         8,
         0xc000,
         0x14000,
         3,
         {11, 22, 33, 22, 33, 11}},
        {"wraps the 32-bit phase",
         1,
         0,
         4,
         0xffff8000,
         0x10000,
         3,
         {11, 11, 22, 33, 0, 0}},
        {"left of the framebuffer", -1, 0, 6, 0, 0x10000, 3, {0}},
        {"right of the framebuffer", WIDTH, 0, 6, 0, 0x10000, 3, {0}},
        {"above the framebuffer", 1, -4, -1, 0, 0x10000, 3, {0}},
        {"below the framebuffer", 1, HEIGHT, HEIGHT + 2, 0, 0x10000, 3, {0}},
        {"empty range", 1, 2, 2, 0, 0x10000, 3, {0}},
        {"empty texture", 1, 0, 6, 0, 0x10000, 0, {0}},
    };

    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
    {
        if (check_column(&cases[i]) != 0)
        {
            return 1;
        }
    }
    return 0;
}
