/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef DOOM_CPU_DEMO1_CPU_H
#define DOOM_CPU_DEMO1_CPU_H

#include "i_system.h"
#include "w_wad.h"

/* Only for read-only renderer inputs. This guest has one embedded IWAD.
 * Keep the engine's pointer types, but never tag or release this storage. */
static inline void *demo1_cpu_lump(int number)
{
    extern const byte *doomgeneric_benchmark_wad;
    extern size_t doomgeneric_benchmark_wad_size;
    if ((unsigned)number >= numlumps)
        I_Error("Invalid texture lump %d", number);
    const lumpinfo_t *lump = &lumpinfo[number];
    size_t offset = lump->position;
    if ((offset & 3) || offset > doomgeneric_benchmark_wad_size ||
        (size_t)lump->size > doomgeneric_benchmark_wad_size - offset)
        I_Error("Invalid texture range for lump %d", number);
    return (void *)(doomgeneric_benchmark_wad + offset);
}

#endif
