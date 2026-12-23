/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "e1m1_tp1.h"

#include "doomdef.h"
#include "i_system.h"
#include "i_video.h"
#include <string.h>

/* The game and its zone allocator live in DDR3. TP1 only sees graphics SRAM,
 * so every submitted pointer must refer to a local copy. Reserve the first
 * 64 KiB for the persistent index buffer. */
enum
{
    FRAME_REGION = 65536,
    COLUMN_BYTES = 1 << TEXEL_PIPELINE_V1_COLUMN_WRAP_BITS,
    FLAT_BYTES = 1 << (2 * TEXEL_PIPELINE_V1_SPAN_TILE_BITS),
    COLUMNS = 512,
    WALLS = 32,
    PLANES = 8
};

struct local_plane
{
    struct tp1_plane descriptor;
    byte top[SCREENWIDTH], bottom[SCREENWIDTH];
    byte flat[FLAT_BYTES];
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
    struct local_plane planes[PLANES];
};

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

byte *e1m1_colormaps(unsigned length)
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

uint32_t e1m1_wall_lights(const void *lights)
{
    uint32_t *slot = local->wall_lights[reserve(&next_wall, WALLS)];
    memcpy(slot, lights, sizeof(local->wall_lights[0]));
    return (uintptr_t)slot;
}

const byte *e1m1_wall_column(const byte *source, unsigned height)
{
    byte *slot = local->columns[reserve(&next_column, COLUMNS)];
    unsigned bytes = height < COLUMN_BYTES ? height : COLUMN_BYTES;
    memcpy(slot, source, bytes);
    if (bytes < COLUMN_BYTES)
        memset(slot + bytes, 0, COLUMN_BYTES - bytes);
    return slot;
}

const byte *e1m1_sprite_column(const byte *source, unsigned count,
                               uint32_t position, uint32_t step)
{
    /* Masked sprite posts can be shorter than a full wall column. Copy only
     * the samples that the original loop would read, including its last one. */
    byte *slot = local->columns[reserve(&next_column, COLUMNS)];
    do
    {
        unsigned index = (position >> FRACBITS) & (COLUMN_BYTES - 1);
        slot[index] = source[index];
        position += step;
    } while (count--);
    return slot;
}

const byte *e1m1_flat(const byte *source)
{
    byte *slot = local->planes[reserve(&next_plane, PLANES)].flat;
    memcpy(slot, source, FLAT_BYTES);
    return slot;
}

void e1m1_plane(const struct tp1_plane *plane)
{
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

    struct local_plane *slot = &local->planes[reserve(&next_plane, PLANES)];
    memcpy(slot->top, (const void *)(uintptr_t)plane->top, sizeof(slot->top));
    memcpy(slot->bottom, (const void *)(uintptr_t)plane->bottom,
           sizeof(slot->bottom));
    memcpy(slot->flat, (const void *)(uintptr_t)plane->source,
           sizeof(slot->flat));
    struct tp1_plane command = *plane;
    command.top = (uintptr_t)slot->top;
    command.bottom = (uintptr_t)slot->bottom;
    command.source = (uintptr_t)slot->flat;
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
