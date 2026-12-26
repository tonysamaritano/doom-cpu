/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include "i_video.h"
#include <stddef.h>
#include <stdint.h>

/* Match tools/arty/pixels.py. Read each group of four indices in a
 * single graphics SRAM transfer, without aliasing the byte buffer. */
static inline uint32_t frame_digest(const uint8_t *indices)
{
    _Static_assert(SCREENWIDTH * SCREENHEIGHT % 4 == 0, "whole frame words");
    uint32_t hash = 2166136261u;
    for (size_t i = 0; i < SCREENWIDTH * SCREENHEIGHT; i += 4)
    {
        uint32_t word;
        __builtin_memcpy(&word, indices + i, sizeof(word));
#if __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
        word = __builtin_bswap32(word);
#endif
        hash = (hash ^ word) * 16777619u;
    }
    return hash;
}
