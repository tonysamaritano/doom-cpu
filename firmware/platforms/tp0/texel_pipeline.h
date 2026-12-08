#ifndef DOOM_CPU_TEXEL_PIPELINE_H
#define DOOM_CPU_TEXEL_PIPELINE_H

#include <stdint.h>

/* Each command draws count + 1 pixels. Use SRAM addresses and a 256-byte
 * aligned colormap disjoint from the destination interval. */
void tp_span(uint8_t *dest, uint32_t count, uint32_t pos, uint32_t step,
             const uint8_t *source, const uint8_t *cmap);
void tp_column(uint8_t *dest, uint32_t count, uint32_t frac, uint32_t fracstep,
               const uint8_t *source, const uint8_t *cmap);

/* Wait for all submitted commands before reading or reusing their buffers. */
void tp_fence(void);

#endif
