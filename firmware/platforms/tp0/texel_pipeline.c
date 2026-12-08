#include "texel_pipeline.h"

static volatile uint32_t *const registers =
    (volatile uint32_t *)(uintptr_t)TP0_BASE;

void tp_fence(void)
{
    while (registers[TEXEL_PIPELINE_REG_STATUS / 4] &
           TEXEL_PIPELINE_STATUS_BUSY)
    {
    }
    // Keep subsequent buffer accesses after the completion poll.
    __asm__ volatile("" ::: "memory");
}
