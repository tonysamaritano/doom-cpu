#include "texel_pipeline.h"
#include "soc.h"
#include "texel_pipeline_regs.h"

static volatile uint32_t *const registers =
    (volatile uint32_t *)(uintptr_t)TP0_BASE;

static void submit(uint32_t go, uint8_t *dest, uint32_t count, uint32_t pos,
                   uint32_t step, const uint8_t *source, const uint8_t *cmap)
{
    registers[TEXEL_PIPELINE_REG_DEST / 4] = (uintptr_t)dest;
    registers[TEXEL_PIPELINE_REG_COUNT / 4] = count;
    registers[TEXEL_PIPELINE_REG_POS / 4] = pos;
    registers[TEXEL_PIPELINE_REG_STEP / 4] = step;
    registers[TEXEL_PIPELINE_REG_SOURCE / 4] = (uintptr_t)source;
    // Publish SRAM setup before notifying the device.
    __asm__ volatile("" ::: "memory");
    registers[go / 4] = (uintptr_t)cmap;
}

void tp_span(uint8_t *dest, uint32_t count, uint32_t pos, uint32_t step,
             const uint8_t *source, const uint8_t *cmap)
{
    submit(TEXEL_PIPELINE_REG_SPAN_GO, dest, count, pos, step, source, cmap);
}

void tp_column(uint8_t *dest, uint32_t count, uint32_t frac, uint32_t fracstep,
               const uint8_t *source, const uint8_t *cmap)
{
    submit(TEXEL_PIPELINE_REG_COLUMN_GO, dest, count, frac, fracstep, source,
           cmap);
}

void tp_fence(void)
{
    while (registers[TEXEL_PIPELINE_REG_STATUS / 4] &
           TEXEL_PIPELINE_STATUS_BUSY)
    {
    }
    // Keep subsequent buffer accesses after the completion poll.
    __asm__ volatile("" ::: "memory");
}
