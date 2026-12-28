#ifndef DOOM_CPU_ARTY_LCD_H
#define DOOM_CPU_ARTY_LCD_H

#include "soc.h"
#include <stdint.h>

enum
{
    LCD_CONFIG = 0,
    LCD_STATUS = 0,
    LCD_PALETTE = 1,
    LCD_PRESENT = 2,
    LCD_FRAMES = 3,
    LCD_IDLE = 1,
    LCD_REPLAY = 2,
    // Stream builds advertise support for panel-only posted PRESENT writes.
    LCD_HAS_PANEL_ONLY = 1 << 2,
    LCD_PRESENT_PANEL_ONLY = 1,
    LCD_WINDOW_MASK = 3,
    LCD_FAST = 2 << 2,
};

static volatile uint32_t *const lcd = (volatile uint32_t *)(uintptr_t)LCD_BASE;

static inline void lcd_set_color(unsigned index, uint16_t rgb565)
{
    lcd[LCD_PALETTE] = (index << 16) | rgb565;
}

/* Stage a full RGB888 palette. Only PRESENT makes the new colors visible. */
static inline void lcd_set_palette(const uint8_t *palette)
{
    for (unsigned i = 0; i < 256; ++i, palette += 3)
    {
        uint16_t rgb565 = ((palette[0] & 0xf8) << 8) |
                          ((palette[1] & 0xfc) << 3) | (palette[2] >> 3);
        lcd_set_color(i, rgb565);
    }
}

/* PRESENT holds the live framebuffer until the graphics engine has
 * copied all indices and the palette. SPI can then overlap rendering. */
static inline void lcd_present(void)
{
    (void)lcd[LCD_PRESENT];
}

static inline uint32_t lcd_wait(void)
{
    while (!(lcd[LCD_STATUS] & LCD_IDLE))
        ;
    return lcd[LCD_FRAMES];
}

#endif
