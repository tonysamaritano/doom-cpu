/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "walls.h"
#include "doomdef.h"
#include "i_system.h"
#include "indexed_frame.h"
#include "r_local.h"

extern fixed_t rw_scale, rw_midtexturemid, rw_toptexturemid,
    rw_bottomtexturemid;
extern lighttable_t **walllights;

enum
{
    FRAME_REGION = 65536,
    COLUMNS = 512,
    ROWS = 32,
    HEIGHT = 128
};
struct staging
{
    byte maps[NUMCOLORMAPS * 256];
    byte columns[COLUMNS][HEIGHT];
    uint32_t rows[ROWS][MAXLIGHTSCALE];
};
_Static_assert(FRAME_SIZE <= FRAME_REGION &&
                   FRAME_REGION + sizeof(struct staging) <= GRAPHICS_SIZE,
               "graphics staging");
_Static_assert(MAXLIGHTSCALE == 48 && LIGHTSCALESHIFT == 12 &&
                   HEIGHT == (1 << TEXEL_PIPELINE_V1_COLUMN_WRAP_BITS),
               "TP1 wall format");

static struct staging *const stage =
    (void *)(uintptr_t)(GRAPHICS_BASE + FRAME_REGION);
static unsigned next_row, next_column;
static boolean queued, context;

void raven_lights(void)
{
    if (W_LumpLength(W_GetNumForName("COLORMAP")) < (int)sizeof(stage->maps))
        I_Error("Short colormap");
    memcpy(stage->maps, colormaps, sizeof(stage->maps));
}

// Independent submissions may still reference a row after its segment
// has finished. Fence at wrap and before the CPU draws planes or sprites.
void NetUpdate(void)
{
    if (queued && (tp1_wait_idle() & TEXEL_PIPELINE_V1_STATUS_ERROR))
        I_Error("TP1 wall");
    queued = false;
}

void raven_walls(void)
{
    context = false;
}

static void begin(void)
{
    if (next_row == ROWS)
    {
        NetUpdate();
        next_row = 0;
    }
    uint32_t *row = stage->rows[next_row++];
    for (unsigned i = 0; i < MAXLIGHTSCALE; ++i)
    {
        unsigned offset = walllights[i] - colormaps;
        if (offset > sizeof(stage->maps) - 256)
            I_Error("Wall light");
        row[i] = (uintptr_t)(stage->maps + offset);
    }
    tp1_notify(TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_BEGIN, 0);
    tp1_wall_context_word((uintptr_t)(ylookup[0] + columnofs[0]));
    tp1_wall_context_word(centery);
    // A staged column already includes the horizontal texture lookup.
    for (unsigned i = 0; i < 5; ++i)
        tp1_wall_context_word(0);
    tp1_wall_context_word((uintptr_t)row);
    tp1_wall_context_word(rw_midtexturemid);
    tp1_wall_context_word(rw_toptexturemid);
    tp1_wall_context_word(rw_bottomtexturemid);
    context = true;
}

void raven_wall(int texture, int column, enum tp1_wall_tier tier)
{
    if (dc_yl > dc_yh)
        return;
    if (detailshift || fixedcolormap || colfunc != R_DrawColumn ||
        R_ColumnBytes(texture, column) < HEIGHT)
    {
        dc_iscale = 0xffffffffu / (unsigned)rw_scale;
        colfunc();
        return;
    }
    if (!context)
        begin();
    if (next_column == COLUMNS)
    {
        NetUpdate();
        next_column = 0;
    }
    byte *pixels = stage->columns[next_column++];
    memcpy(pixels, dc_source, HEIGHT);
    tp1_submit_wall(dc_x, dc_yl, dc_yh, tier, 0, rw_scale, pixels);
    queued = true;
}
