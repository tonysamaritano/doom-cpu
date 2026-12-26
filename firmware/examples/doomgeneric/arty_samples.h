/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef DOOM_CPU_ARTY_SAMPLES_H
#define DOOM_CPU_ARTY_SAMPLES_H

#include "texel_pipeline_v1_regs.h"
#include <stdint.h>
#include <string.h>

enum
{
    ARTY_COLUMN_BYTES = 1 << TEXEL_PIPELINE_V1_COLUMN_WRAP_BITS,
    ARTY_FRAC_BITS = 16
};

/* E1M1 can supply a wall shorter than TP1's fixed column wrap. */
static inline void arty_copy_wall(uint8_t *slot, const uint8_t *source,
                                  unsigned height)
{
    unsigned bytes = height < ARTY_COLUMN_BYTES ? height : ARTY_COLUMN_BYTES;
    memcpy(slot, source, bytes);
    if (bytes < ARTY_COLUMN_BYTES)
        memset(slot + bytes, 0, ARTY_COLUMN_BYTES - bytes);
}

/* Match the source alignment without widening the sampled range. The
 * extra word keeps adjacent slots aligned after a shift of 0..3 bytes. */
struct arty_sample_slot
{
    _Alignas(4) uint8_t bytes[ARTY_COLUMN_BYTES + 4];
};

static inline uint8_t *arty_sample_data(struct arty_sample_slot *slot,
                                        const uint8_t *source)
{
    return slot->bytes + ((uintptr_t)source & 3);
}

/* Count is the distance to the last pixel, so zero means one sample.
 * Only sampled bytes are safe to read from a short patch post. */
static inline void arty_copy_samples(uint8_t *slot, const uint8_t *source,
                                     unsigned count, uint32_t position,
                                     uint32_t step)
{
    const uint32_t unit = 1u << ARTY_FRAC_BITS;
    const unsigned mask = ARTY_COLUMN_BYTES - 1;
    if (step <= unit)
    {
        /* Adjacent samples advance by zero or one. Count crossings before
         * masking so a full turn cannot be mistaken for a single byte.
         * A screen column has at most 200 pixels, so the delta fits. */
        unsigned first = (position >> ARTY_FRAC_BITS) & mask;
        uint32_t delta = (position & (unit - 1)) + count * step;
        unsigned bytes = (delta >> ARTY_FRAC_BITS) + 1;
        if (bytes >= ARTY_COLUMN_BYTES)
        {
            memcpy(slot, source, ARTY_COLUMN_BYTES);
            return;
        }
        unsigned tail = ARTY_COLUMN_BYTES - first;
        if (bytes > tail)
        {
            memcpy(slot, source, bytes - tail);
            bytes = tail;
        }
        memcpy(slot + first, source + first, bytes);
        return;
    }

    /* Larger steps can skip bytes. Preserve the renderer's exact picks. */
    do
    {
        unsigned index = (position >> ARTY_FRAC_BITS) & mask;
        slot[index] = source[index];
        position += step;
    } while (count--);
}

#endif
