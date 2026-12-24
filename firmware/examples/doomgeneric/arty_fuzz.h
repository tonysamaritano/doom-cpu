/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef DOOM_CPU_ARTY_FUZZ_H
#define DOOM_CPU_ARTY_FUZZ_H

#include "texel_pipeline_v1_regs.h"
#include <stdint.h>
#include <string.h>

/* Keep the fuzz map on the CPU side of the graphics bridge. Refresh it
 * after every load, even when the COLORMAP lump reuses its old address. */
extern uint8_t arty_fuzz_row[256];

static inline void arty_init_fuzz(const uint8_t *colormaps)
{
    memcpy(arty_fuzz_row, colormaps + 6 * 256, sizeof(arty_fuzz_row));
}

static inline void arty_clip_fuzz(int *lo, int *hi, int height)
{
    if (!*lo)
        *lo = 1;
    if (*hi == height - 1)
        *hi = height - 2;
}

/* Full-detail Doom offsets are exactly one row above or below. After
 * the first pixel the upper neighbor is the value we just stored.
 * The caller fences TP1 and passes the inclusive distance to the end. */
static inline unsigned arty_draw_fuzz(uint8_t *dest, unsigned count,
                                      const int *offsets, unsigned period,
                                      unsigned phase)
{
    uint8_t previous = dest[-(int)TEXEL_PIPELINE_V1_STRIDE];
    do
    {
        uint8_t index =
            offsets[phase] < 0 ? previous : dest[TEXEL_PIPELINE_V1_STRIDE];
        previous = arty_fuzz_row[index];
        *dest = previous;
        if (++phase == period)
            phase = 0;
        dest += TEXEL_PIPELINE_V1_STRIDE;
    } while (count--);
    return phase;
}

#endif
