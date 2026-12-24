/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef DOOM_CPU_ARTY_EDGES_H
#define DOOM_CPU_ARTY_EDGES_H

#include <stdint.h>
#include <string.h>

/* Both buffers begin at the aligned pad before the top edge. Include the
 * words containing both endpoints so TP1 can still index by absolute X. */
static inline void arty_copy_edge(uint8_t *dst, const uint8_t *src,
                                  unsigned offset, unsigned minx, unsigned maxx)
{
    unsigned first = (offset + minx) & ~3u;
    unsigned end = (offset + maxx + 4) & ~3u;
    memcpy(dst + first, src + first, end - first);
}

#endif
