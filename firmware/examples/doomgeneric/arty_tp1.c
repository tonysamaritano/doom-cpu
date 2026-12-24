/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "arty_tp1.h"

#include "arty_edges.h"
#include "arty_samples.h"
#include "doomdef.h"
#include "i_system.h"
#include "i_video.h"
#ifdef ARTY_DEMO1
#include "r_data.h"
#include "w_wad.h"
#include "z_zone.h"
#endif
#include <stddef.h>
#include <string.h>

/* The game and its zone allocator live in DDR3. TP1 only sees graphics SRAM,
 * so every submitted pointer must refer to a local copy. Reserve the first
 * 64 KiB for the persistent index buffer. */
enum
{
    FRAME_REGION = 65536,
    COLUMN_BYTES = ARTY_COLUMN_BYTES,
    FLAT_BYTES = 1 << (2 * TEXEL_PIPELINE_V1_SPAN_TILE_BITS),
    COLUMNS = 512,
    SAMPLES = 128,
    WAYS = 4,
    SETS = COLUMNS / WAYS,
    WALLS = 32,
    PLANES = 8,
#ifdef ARTY_DEMO1
    PLANE_SLOTS = 16,
#endif
    EDGE_START = offsetof(visplane_t, pad1),
    EDGE_TOP = offsetof(visplane_t, top) - EDGE_START,
    EDGE_BOTTOM = offsetof(visplane_t, bottom) - EDGE_START,
    EDGE_BYTES = sizeof(visplane_t) - EDGE_START
};

/* Mirror Doom's four guard bytes. The last word of top and first word of
 * bottom can overlap, but both copies read the same word of the visplane. */
_Static_assert(_Alignof(visplane_t) >= 4 && EDGE_START % 4 == 0 &&
                   EDGE_BYTES % 4 == 0,
               "visplane edge storage must cover complete words");

struct local_plane
{
    struct tp1_plane descriptor;
    _Alignas(4) byte edges[EDGE_BYTES];
#ifndef ARTY_DEMO1
    byte flat[FLAT_BYTES];
#endif
    uint32_t lights[128];
};

struct graphics
{
    _Alignas(256) byte colormaps[34 * 256];
    fixed_t sine[5 * FINEANGLES / 4];
    fixed_t slopes[SCREENHEIGHT], scales[SCREENWIDTH];
    angle_t angles[SCREENWIDTH];
    byte columns[COLUMNS][COLUMN_BYTES];
    uint32_t wall_lights[WALLS][48];
#ifdef ARTY_DEMO1
    struct local_plane planes[PLANE_SLOTS];
    byte flats[PLANES][FLAT_BYTES];
    struct arty_sample_slot samples[SAMPLES];
#else
    struct local_plane planes[PLANES];
#endif
};

_Static_assert(FRACBITS == ARTY_FRAC_BITS &&
                   SCREENHEIGHT <= (UINT32_MAX >> FRACBITS),
               "TP1 sample positions must fit in 16.16");
_Static_assert(FRAME_REGION >= SCREENWIDTH * SCREENHEIGHT,
               "frame region too small");
_Static_assert((GRAPHICS_BASE + FRAME_REGION) % _Alignof(struct graphics) == 0,
               "local colormaps require aligned graphics storage");
_Static_assert(FRAME_REGION + sizeof(struct graphics) <= GRAPHICS_SIZE,
               "TP1 staging exceeds graphics SRAM");

static struct graphics *const local =
    (struct graphics *)(uintptr_t)(GRAPHICS_BASE + FRAME_REGION);
static unsigned next_column, next_wall, next_plane;
static bool view_copied;

void tp_fence(void)
{
    if (tp1_wait_idle() & TEXEL_PIPELINE_V1_STATUS_ERROR)
        I_Error("TP1: invalid local renderer command");
}

void tp1_fence_planes(void)
{
    /* No queued job holds references into the DDR zone. */
}

byte *arty_colormaps(unsigned length)
{
    if (length != sizeof(local->colormaps))
        I_Error("Unexpected COLORMAP size");
    return local->colormaps;
}

void tp1_init_tables(void)
{
    memcpy(local->sine, finesine, sizeof(local->sine));
}

/* Hold every submitted array through the last store of its job. A segment's
 * lighting table can outlive multiple batches of columns. */
static unsigned reserve(unsigned *next, unsigned count)
{
    if (*next == count)
    {
        tp_fence();
        *next = 0;
    }
    return (*next)++;
}

uint32_t arty_wall_lights(const void *lights)
{
    uint32_t *slot = local->wall_lights[reserve(&next_wall, WALLS)];
    memcpy(slot, lights, sizeof(local->wall_lights[0]));
    return (uintptr_t)slot;
}

#ifdef ARTY_DEMO1
/* Full opaque columns from the fixed IWAD are immutable. Key them using
 * Doom's translated texture and wrapped column, never a purgeable pointer.
 * Hits don't update the FIFO or write any graphics memory. */
extern int *texturewidthmask;
struct column_set
{
    uint32_t keys[WAYS];
    unsigned next;
};
static struct column_set columns[SETS];

const byte *demo1_wall_column(int texture, int column)
{
    unsigned x = (unsigned)column & texturewidthmask[texture];
    unsigned index = ((unsigned)texture ^ x) % SETS;
    struct column_set *set = &columns[index];
    /* WAD texture widths are positive signed shorts. Zero means vacant. */
    uint32_t key = ((uint32_t)texture << 16) | (x + 1);
    for (unsigned way = 0; way < WAYS; ++way)
        if (set->keys[way] == key)
            return local->columns[index * WAYS + way];

    unsigned way = set->next;
    byte *slot = local->columns[index * WAYS + way];
    if (set->keys[way])
        tp_fence();
    memcpy(slot, R_GetColumn(texture, x), COLUMN_BYTES);
    set->keys[way] = key;
    set->next = (way + 1) % WAYS;
    return slot;
}
#else
const byte *arty_wall_column(const byte *source, unsigned height)
{
    byte *slot = local->columns[reserve(&next_column, COLUMNS)];
    unsigned bytes = height < COLUMN_BYTES ? height : COLUMN_BYTES;
    memcpy(slot, source, bytes);
    if (bytes < COLUMN_BYTES)
        memset(slot + bytes, 0, COLUMN_BYTES - bytes);
    return slot;
}
#endif

const byte *arty_sprite_column(const byte *source, unsigned count,
                               uint32_t position, uint32_t step)
{
#ifdef ARTY_DEMO1
    byte *slot = arty_sample_data(
        &local->samples[reserve(&next_column, SAMPLES)], source);
#else
    byte *slot = local->columns[reserve(&next_column, COLUMNS)];
#endif
    arty_copy_samples(slot, source, count, position, step);
    return slot;
}

#ifdef ARTY_DEMO1
/* The flat payload and the descriptor in a plane slot have independent
 * lifetimes. Reusing a descriptor never invalidates a resident flat. */
static unsigned flat_keys[PLANES], next_flat;

static byte *replace_flat(unsigned key)
{
    unsigned slot = next_flat;
    next_flat = (slot + 1) % PLANES;
    if (flat_keys[slot])
        tp_fence();
    flat_keys[slot] = key;
    return local->flats[slot];
}

const byte *demo1_flat(int lump)
{
    unsigned key = (unsigned)lump + 1;
    for (unsigned i = 0; i < PLANES; ++i)
        if (flat_keys[i] == key)
            return local->flats[i];

    byte *slot = replace_flat(key);
    memcpy(slot, W_CacheLumpNum(lump, PU_STATIC), FLAT_BYTES);
    W_ReleaseLumpNum(lump);
    return slot;
}
#endif

const byte *arty_flat(const byte *source)
{
#ifdef ARTY_DEMO1
    /* Individual spans have no lump identity. Keep their slot busy. */
    byte *slot = replace_flat(UINT32_MAX);
#else
    byte *slot = local->planes[reserve(&next_plane, PLANES)].flat;
#endif
    memcpy(slot, source, FLAT_BYTES);
    return slot;
}

void arty_plane(const struct tp1_plane *plane, const visplane_t *visplane)
{
    unsigned minx = visplane->minx, maxx = visplane->maxx;
    if (minx > maxx || maxx >= SCREENWIDTH)
        I_Error("TP1: invalid plane bounds");

    /* View geometry stays fixed for this one frame. The engine initializes
     * these tables after R_InitPlanes, before submitting the first plane. */
    if (!view_copied)
    {
        memcpy(local->slopes, (const void *)(uintptr_t)plane->yslope,
               sizeof(local->slopes));
        memcpy(local->scales, (const void *)(uintptr_t)plane->distscale,
               sizeof(local->scales));
        memcpy(local->angles, (const void *)(uintptr_t)plane->xtoviewangle,
               sizeof(local->angles));
        view_copied = true;
    }

#ifdef ARTY_DEMO1
    /* Each slot issues one valid PLANE_GO. The Arty
     * bridge orders later SRAM stores behind that GO and all intervening
     * GOs. With eight queued and one active, setup has finished with this
     * descriptor, its edges and its lights by the time the ring wraps.
     * Pixels still use the flat and colormap. Keep those live separately. */
    _Static_assert(PLANE_SLOTS > TEXEL_PIPELINE_V1_SETUP_QUEUE_DEPTH + 1,
                   "plane ring must exceed setup capacity");
    struct local_plane *slot = &local->planes[next_plane];
    next_plane = (next_plane + 1) % PLANE_SLOTS;
#else
    struct local_plane *slot = &local->planes[reserve(&next_plane, PLANES)];
#endif
    const byte *edges = (const byte *)visplane + EDGE_START;
    arty_copy_edge(slot->edges, edges, EDGE_TOP, minx, maxx);
    arty_copy_edge(slot->edges, edges, EDGE_BOTTOM, minx, maxx);
    struct tp1_plane command = *plane;
    command.top = (uintptr_t)(slot->edges + EDGE_TOP);
    command.bottom = (uintptr_t)(slot->edges + EDGE_BOTTOM);
    command.range = (minx << TEXEL_PIPELINE_V1_PLANE_MINX_SHIFT) |
                    (maxx << TEXEL_PIPELINE_V1_PLANE_MAXX_SHIFT);
#ifndef ARTY_DEMO1
    memcpy(slot->flat, (const void *)(uintptr_t)plane->source,
           sizeof(slot->flat));
    command.source = (uintptr_t)slot->flat;
#endif
    command.yslope = (uintptr_t)local->slopes;
    command.distscale = (uintptr_t)local->scales;
    command.xtoviewangle = (uintptr_t)local->angles;
    command.finesine = (uintptr_t)local->sine;
    if (!(command.light & TEXEL_PIPELINE_V1_PLANE_FIXED_LIGHT))
    {
        memcpy(slot->lights, (const void *)(uintptr_t)command.light,
               sizeof(slot->lights));
        command.light = (uintptr_t)slot->lights;
    }
    slot->descriptor = command;
    tp1_notify(TEXEL_PIPELINE_V1_REG_PLANE_GO, (uintptr_t)&slot->descriptor);
}
