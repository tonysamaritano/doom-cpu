#pragma once
#include <stdint.h>

extern uint32_t registers[4], pins;
extern uint8_t doom_framebuffer[];
#define LCD_BASE registers
#define GRAPHICS_BASE doom_framebuffer
#define INPUTS_BASE (&pins)

#ifdef METER_BASE
// Keep the generated word layout, replacing only the physical base.
extern uint32_t meter_words[16];
#undef METER_BASE
#define METER_BASE meter_words
#endif

extern uint32_t counters[8];
#define PERF_BASE counters
#define PERF_SIZE sizeof(counters)
