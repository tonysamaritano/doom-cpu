/* Eight vertical RGB565 bars. A black square with a white center marks
 * the upper left so rotation and byte order can be checked separately. */
#include "lcd.h"
#include "readback.h"

void main(void)
{
    static const uint16_t colors[] = {0xffff, 0xffe0, 0x07ff, 0x07e0,
                                      0xf81f, 0xf800, 0x001f, 0x0000};
    volatile uint8_t *frame = (volatile uint8_t *)(uintptr_t)GRAPHICS_BASE;
    lcd[LCD_CONFIG] = 0; /* 240 by 180 at 8.125 MHz. */
    for (unsigned i = 0; i < 8; ++i)
        lcd_set_color(i, colors[i]);
    for (unsigned y = 0; y < 200; ++y)
        for (unsigned x = 0; x < 320; ++x)
        {
            unsigned index = x / 40;
            if (x < 16 && y < 16)
                index = (x >= 4 && x < 12 && y >= 4 && y < 12) ? 0 : 7;
            frame[y * 320 + x] = index;
        }

    lcd_present();
    if (lcd_wait() != 1)
        serve_frame("FAIL", frame);
    serve_frame("BARS", frame);
}
