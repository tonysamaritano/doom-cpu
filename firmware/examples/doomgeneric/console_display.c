/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_display.h"
#include "doom_tp1.h"
#include "doomgeneric.h"
#include "i_timer.h"
#include "irq_timer.h"
#ifdef ARTY_LCD
#include "../arty-game-boot/lcd.h"
#include "i_video.h"
#ifdef ARTY_STREAM
#include "ethernet.h"
#include "protocol.h"
#include "scanout.h"
#include <nuttx/config.h>

static bool attached;
bool stream_attach(const uint8_t peer[6], uint32_t session)
{
    if (!(lcd[LCD_STATUS] & LCD_IDLE))
        return false;
    scanout_headers(lcd + LCD_CONFIG, peer, rd32_ethernet_address(),
                    CONFIG_NETINIT_IPADDR, STREAM_PEER, STREAM_VIDEO, session);
    attached = true;
    return true;
}

void stream_detach(void)
{
    attached = false;
}
#endif

void I_SetPalette(byte *palette)
{
    lcd_set_palette(palette);
}
#endif

void DG_DrawFrame(void)
{
    tp_fence();
#ifdef ARTY_STREAM
    if (attached && (lcd[LCD_STATUS] & LCD_IDLE))
        lcd[LCD_PRESENT] = 0;
#elif defined(ARTY_LCD)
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
