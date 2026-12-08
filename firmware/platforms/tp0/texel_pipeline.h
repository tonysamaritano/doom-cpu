#ifndef DOOM_CPU_TEXEL_PIPELINE_H
#define DOOM_CPU_TEXEL_PIPELINE_H

#include "soc.h"
#include "texel_pipeline_regs.h"
#include <stdint.h>

/* Each command draws count + 1 pixels. Use SRAM addresses and a 256-byte
 * aligned colormap disjoint from the destination interval. */
static inline void tp_submit(uint32_t go, uint8_t *dest, uint32_t count,
                             uint32_t pos, uint32_t step, const uint8_t *source,
                             const uint8_t *cmap)
{
    volatile uint32_t *const registers =
        (volatile uint32_t *)(uintptr_t)TP0_BASE;
    registers[TEXEL_PIPELINE_REG_DEST / 4] = (uintptr_t)dest;
    registers[TEXEL_PIPELINE_REG_COUNT / 4] = count;
    registers[TEXEL_PIPELINE_REG_POS / 4] = pos;
    registers[TEXEL_PIPELINE_REG_STEP / 4] = step;
    registers[TEXEL_PIPELINE_REG_SOURCE / 4] = (uintptr_t)source;
    // Keep ordinary SRAM accesses on their side of the notification.
    __asm__ volatile("" ::: "memory");
    registers[go / 4] = (uintptr_t)cmap;
    __asm__ volatile("" ::: "memory");
}

static inline void tp_span(uint8_t *dest, uint32_t count, uint32_t pos,
                           uint32_t step, const uint8_t *source,
                           const uint8_t *cmap)
{
    tp_submit(TEXEL_PIPELINE_REG_SPAN_GO, dest, count, pos, step, source, cmap);
}

static inline void tp_column(uint8_t *dest, uint32_t count, uint32_t frac,
                             uint32_t fracstep, const uint8_t *source,
                             const uint8_t *cmap)
{
    tp_submit(TEXEL_PIPELINE_REG_COLUMN_GO, dest, count, frac, fracstep, source,
              cmap);
}

/* Wait for all submitted commands before reading or reusing their buffers. */
void tp_fence(void);

#endif
