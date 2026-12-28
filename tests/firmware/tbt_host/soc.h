#pragma once
#include <stdint.h>

extern uint32_t registers[4], pins;
extern uint8_t doom_framebuffer[];
#define LCD_BASE registers
#define GRAPHICS_BASE doom_framebuffer
#define INPUTS_BASE (&pins)
