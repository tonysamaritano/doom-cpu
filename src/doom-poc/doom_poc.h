#ifndef DOOM_POC_H
#define DOOM_POC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C"
{
#endif

    // Draw a column of palette indices in [top, bottom), clipped to the
    // framebuffer. stride is measured in bytes. start gives the texture
    // position at top. start and step are unsigned 16.16 values that wrap at 32
    // bits. The integer part wraps separately at texture_height when sampling
    // the texture column.
    void doom_poc_draw_column(uint8_t *pixels, unsigned width, unsigned height,
                              unsigned stride, int x, int top, int bottom,
                              const uint8_t *texture, unsigned texture_height,
                              uint32_t start, uint32_t step);

#ifdef __cplusplus
}
#endif

#endif
