/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "walls.h"
#include "i_system.h"
#include "staging.h"

extern fixed_t rw_scale, rw_midtexturemid, rw_toptexturemid,
    rw_bottomtexturemid;
extern lighttable_t **walllights;
extern int *texturewidthmask;

_Static_assert(MAXLIGHTSCALE == 48 && LIGHTSCALESHIFT == 12 &&
                   HEIGHT == (1 << TEXEL_PIPELINE_V1_COLUMN_WRAP_BITS),
               "TP1 wall format");

enum
{
    WAYS = 4,
    SETS = COLUMNS / WAYS
};
struct column_set
{
    uint32_t key[WAYS];
    unsigned next;
};
static struct column_set columns[SETS];
static boolean context;

void raven_walls(void)
{
    context = false;
}

static void begin(void)
{
    unsigned light = 0;
    while (light < LIGHTLEVELS && walllights != scalelight[light])
        ++light;
    if (light == LIGHTLEVELS)
        I_Error("Wall light");
    tp1_notify(TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_BEGIN, 0);
    tp1_wall_context_word((uintptr_t)(ylookup[0] + columnofs[0]));
    tp1_wall_context_word(centery);
    // A staged column already includes the horizontal texture lookup.
    for (unsigned i = 0; i < 5; ++i)
        tp1_wall_context_word(0);
    tp1_wall_context_word((uintptr_t)stage->rows[light]);
    tp1_wall_context_word(rw_midtexturemid);
    tp1_wall_context_word(rw_toptexturemid);
    tp1_wall_context_word(rw_bottomtexturemid);
    context = true;
}

// Like DOOM, key opaque pixels by translated texture and wrapped column.
// The source pointer may be reused when the zone allocator purges a lump.
static const byte *column_pixels(int texture, int column)
{
    unsigned x = (unsigned)column & texturewidthmask[texture];
    unsigned index = ((unsigned)texture ^ x) % SETS;
    struct column_set *set = &columns[index];
    uint32_t key = ((uint32_t)texture << 16) | (x + 1);
    for (unsigned way = 0; way < WAYS; ++way)
        if (set->key[way] == key)
            return stage->columns[index * WAYS + way];

    if (R_ColumnBytes(texture, x) < HEIGHT)
        return NULL;
    unsigned way = set->next;
    byte *slot = stage->columns[index * WAYS + way];
    if (set->key[way])
        NetUpdate();
    memcpy(slot, R_GetColumn(texture, x), HEIGHT);
    set->key[way] = key;
    set->next = (way + 1) % WAYS;
    return slot;
}

void raven_wall(int texture, int column, enum tp1_wall_tier tier)
{
    if (dc_yl > dc_yh)
        return;
    const byte *pixels = NULL;
    if (!detailshift && !fixedcolormap && colfunc == R_DrawColumn)
        pixels = column_pixels(texture, column);
    if (!pixels)
    {
        unsigned index = rw_scale >> LIGHTSCALESHIFT;
        if (index >= MAXLIGHTSCALE)
            index = MAXLIGHTSCALE - 1;
        dc_colormap = walllights[index];
        dc_source = R_GetColumn(texture, column);
        dc_iscale = 0xffffffffu / (unsigned)rw_scale;
        colfunc();
        return;
    }
    if (!context)
        begin();
    tp1_submit_wall(dc_x, dc_yl, dc_yh, tier, 0, rw_scale, pixels);
    queued = true;
}
