#pragma once
#include <stdint.h>

extern uint32_t registers[4], pins;
extern uint8_t pixels[];
#define LCD_BASE registers
#define GRAPHICS_BASE pixels
#define INPUTS_BASE (&pins)
