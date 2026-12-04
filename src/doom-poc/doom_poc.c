#include "doom_poc.h"

#include <stddef.h>

void doom_poc_draw_column(uint8_t *pixels, unsigned width, unsigned height,
                          unsigned stride, int x, int top, int bottom,
                          const uint8_t *texture, unsigned texture_height,
                          uint32_t start, uint32_t step)
{
    if (!pixels || !texture || texture_height == 0 || stride < width || x < 0 ||
        (unsigned)x >= width || bottom <= 0)
    {
        return;
    }

    unsigned first_row = top < 0 ? 0 : (unsigned)top;
    unsigned end_row = (unsigned)bottom < height ? (unsigned)bottom : height;
    uint32_t phase = start;
    if (top < 0)
    {
        uint32_t skipped_rows = 0u - (uint32_t)top;
        phase += skipped_rows * step;
    }

    unsigned mask = texture_height - 1;
    int power_of_two = (texture_height & mask) == 0;
    size_t offset = (size_t)first_row * stride + (unsigned)x;
    for (unsigned y = first_row; y < end_row; ++y)
    {
        unsigned row = phase >> 16;
        pixels[offset] =
            texture[power_of_two ? row & mask : row % texture_height];
        offset += stride;
        phase += step;
    }
}
