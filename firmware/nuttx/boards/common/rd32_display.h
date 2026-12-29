#pragma once
#include "lcd.h"
#include "scanout.h"
#include <stdbool.h>

// The panel owner already has a flat framebuffer mapping. Keep the posted
// command and the busy test as single register accesses on the draw path.
static inline uint32_t rd32_panel_status(void)
{
    return lcd[LCD_STATUS];
}

static inline bool rd32_panel_idle(uint32_t status)
{
    return status & LCD_IDLE;
}

static inline bool rd32_panel_only(uint32_t status)
{
    return status & LCD_HAS_PANEL_ONLY;
}

static inline void rd32_panel_present(bool mirror)
{
    lcd[LCD_PRESENT] = mirror ? 0 : LCD_PRESENT_PANEL_ONLY;
}

static inline void rd32_panel_color(unsigned index, uint16_t color)
{
    lcd_set_color(index, color);
}

static inline void rd32_panel_palette(const uint8_t *colors)
{
    lcd_set_palette(colors);
}

static inline void rd32_panel_stream(const uint8_t dest[6],
                                     const uint8_t src[6], uint32_t local,
                                     uint32_t peer, uint16_t port,
                                     uint32_t session)
{
    scanout_headers(lcd + LCD_CONFIG, dest, src, local, peer, port, session);
}
