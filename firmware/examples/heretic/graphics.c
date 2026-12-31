/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "i_system.h"
#include "indexed_frame.h"
#include "span.h"
#include "staging.h"

enum
{
    FRAME_REGION = 65536
};
_Static_assert(FRAME_SIZE <= FRAME_REGION &&
                   FRAME_REGION + sizeof(struct staging) <= GRAPHICS_SIZE,
               "graphics staging");
_Static_assert(TEXEL_PIPELINE_V1_SPAN_TILE_BITS == 6 && FRACBITS == 16,
               "TP1 span format");

struct staging *const stage = (void *)(uintptr_t)(GRAPHICS_BASE + FRAME_REGION);
boolean queued;
static unsigned next_flat;
static unsigned flat_keys[FLATS];

// R_RenderPlayerView calls this between walls, planes and masked objects.
// A slot may also be reused mid-pass once all readers have finished.
void NetUpdate(void)
{
    if (queued && (tp1_wait_idle() & TEXEL_PIPELINE_V1_STATUS_ERROR))
        I_Error("TP1 renderer");
    queued = false;
}

static byte *local_map(lighttable_t *map)
{
    unsigned offset = map - colormaps;
    if (offset > sizeof(stage->maps) - 256)
        I_Error("Invalid light map");
    return stage->maps + offset;
}

void raven_lights(void)
{
    if (W_LumpLength(W_GetNumForName("COLORMAP")) < (int)sizeof(stage->maps))
        I_Error("Short colormap");
    memcpy(stage->maps, colormaps, sizeof(stage->maps));
}

// Wall lighting changes with the view size.
void raven_view(void)
{
    for (int i = 0; i < LIGHTLEVELS; ++i)
        for (int j = 0; j < MAXLIGHTSCALE; ++j)
            stage->rows[i][j] = (uintptr_t)local_map(scalelight[i][j]);
}

// Animated flats arrive as the resolved lump for this tic. The cache
// stores pixels, never pointers into the engine's purgeable zone.
const byte *raven_flat(int lump)
{
    unsigned key = (unsigned)lump + 1;
    for (unsigned i = 0; i < FLATS; ++i)
        if (flat_keys[i] == key)
            return stage->flats[i];

    if (W_LumpLength(lump) < FLAT_BYTES)
        return NULL;
    unsigned slot = next_flat;
    next_flat = (slot + 1) % FLATS;
    if (flat_keys[slot])
        NetUpdate();
    memcpy(stage->flats[slot], ds_source, FLAT_BYTES);
    flat_keys[slot] = key;
    return stage->flats[slot];
}

void raven_span(const byte *source)
{
    byte *dest = ylookup[ds_y] + columnofs[ds_x1];
    byte *map = local_map(ds_colormap);
    uint32_t x = raven_coord(ds_xfrac), y = raven_coord(ds_yfrac);
    uint32_t dx = raven_coord(ds_xstep), dy = raven_coord(ds_ystep);
    uint32_t step = raven_step(dx, dy);
    unsigned length = ds_x2 - ds_x1 + 1;
    while (length)
    {
        unsigned n = raven_run(x, y, dx, dy, step, length);
        tp_span(dest, n - 1, raven_pack(x, y), step, source, map);
        dest += n;
        x += n * dx;
        y += n * dy;
        length -= n;
    }
    queued = true;
}
