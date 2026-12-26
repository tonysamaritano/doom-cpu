/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_display.h"
#include "doom_tp1.h"
#include "doomgeneric.h"
#include "i_timer.h"
#include "irq_timer.h"
#ifdef ARTY_LCD
#include "../arty-game-boot/lcd.h"
#include "i_video.h"

void I_SetPalette(byte *palette)
{
    lcd_set_palette(palette);
}
#endif

void DG_DrawFrame(void)
{
    tp_fence();
#ifdef ARTY_LCD
    /* A busy PRESENT stalls the CPU, including interrupt service. Skip
     * that draw and take the newest picture once the panel is idle. */
    if (lcd[LCD_STATUS] & LCD_IDLE)
    {
        lcd[LCD_CONFIG] = LCD_FAST;
        lcd_present();
    }
#endif
}

static uint32_t counter(void)
{
    return timer_word(IRQ_TIMER_COUNT_LO);
}

bool console_drain_tp1(const volatile uint32_t *status)
{
    /* Exit may already be running I_Error. Do not recurse through tp_fence
     * or depend on a scheduler tick. Allow one game tic for posted jobs. */
    return console_poll_tp1(status, counter, IRQ_TIMER_HZ / TICRATE);
}
