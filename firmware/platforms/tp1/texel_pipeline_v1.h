#ifndef DOOM_CPU_TEXEL_PIPELINE_V1_H
#define DOOM_CPU_TEXEL_PIPELINE_V1_H

#include "soc.h"
#include "texel_pipeline_v1_regs.h"
#include <stdint.h>

static volatile uint32_t *const tp1_registers =
    (volatile uint32_t *)(uintptr_t)TP1_BASE;

enum tp1_wall_tier
{
    TP1_WALL_SOLID = TEXEL_PIPELINE_V1_WALL_TIER_SOLID,
    TP1_WALL_UPPER = TEXEL_PIPELINE_V1_WALL_TIER_UPPER,
    TP1_WALL_LOWER = TEXEL_PIPELINE_V1_WALL_TIER_LOWER,
};

struct tp1_plane
{
    uint32_t framebuffer;
    uint32_t source;
    uint32_t top;
    uint32_t bottom;
    uint32_t range;
    int32_t height;
    int32_t viewx;
    int32_t viewy;
    uint32_t viewangle;
    int32_t basexscale;
    int32_t baseyscale;
    uint32_t yslope;
    uint32_t distscale;
    uint32_t xtoviewangle;
    uint32_t finesine;
    uint32_t light;
};

_Static_assert(sizeof(struct tp1_plane) ==
                   TEXEL_PIPELINE_V1_PLANE_WORDS * sizeof(uint32_t),
               "TP1 plane descriptor must match the MMIO ABI");

static inline void tp1_notify(uint32_t reg, uint32_t value)
{
    __asm__ volatile("" ::: "memory");
    tp1_registers[reg / 4] = value;
    __asm__ volatile("" ::: "memory");
}

static inline void tp_submit(uint32_t go, uint8_t *dest, uint32_t count,
                             uint32_t pos, uint32_t step, const uint8_t *source,
                             const uint8_t *cmap)
{
    tp1_registers[TEXEL_PIPELINE_V1_REG_DEST / 4] = (uintptr_t)dest;
    tp1_registers[TEXEL_PIPELINE_V1_REG_COUNT / 4] = count;
    tp1_registers[TEXEL_PIPELINE_V1_REG_POS / 4] = pos;
    tp1_registers[TEXEL_PIPELINE_V1_REG_STEP / 4] = step;
    tp1_registers[TEXEL_PIPELINE_V1_REG_SOURCE / 4] = (uintptr_t)source;
    tp1_notify(go, (uintptr_t)cmap);
}

static inline void tp_span(uint8_t *dest, uint32_t count, uint32_t pos,
                           uint32_t step, const uint8_t *source,
                           const uint8_t *cmap)
{
    tp_submit(TEXEL_PIPELINE_V1_REG_SPAN_GO, dest, count, pos, step, source,
              cmap);
}

static inline void tp_column(uint8_t *dest, uint32_t count, uint32_t frac,
                             uint32_t fracstep, const uint8_t *source,
                             const uint8_t *cmap)
{
    tp_submit(TEXEL_PIPELINE_V1_REG_COLUMN_GO, dest, count, frac, fracstep,
              source, cmap);
}

static inline void tp1_wall_context_word(uint32_t value)
{
    tp1_registers[TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_DATA / 4] = value;
}

/* The caller supplies the high geometry bits from the resident directory.
 * A zero directory field selects the staged path with a direct source. */
static inline void tp1_submit_wall(unsigned x, unsigned ylo, unsigned yhi,
                                   enum tp1_wall_tier tier, uint32_t directory,
                                   uint32_t scale, const void *source)
{
    tp1_registers[TEXEL_PIPELINE_V1_REG_WALL_GEOMETRY / 4] =
        (x << TEXEL_PIPELINE_V1_WALL_X_SHIFT) |
        (ylo << TEXEL_PIPELINE_V1_WALL_YLO_SHIFT) |
        (yhi << TEXEL_PIPELINE_V1_WALL_YHI_SHIFT) |
        ((uint32_t)tier << TEXEL_PIPELINE_V1_WALL_TIER_SHIFT) | directory;
    tp1_registers[TEXEL_PIPELINE_V1_REG_WALL_SCALE / 4] = scale;
    tp1_notify(TEXEL_PIPELINE_V1_REG_WALL_GO, (uintptr_t)source);
}

static inline uint32_t tp1_wait_idle(void)
{
    uint32_t status;
    do
    {
        status = tp1_registers[TEXEL_PIPELINE_V1_REG_STATUS / 4];
    } while (status & TEXEL_PIPELINE_V1_STATUS_BUSY);
    __asm__ volatile("" ::: "memory");
    return status;
}

#endif
