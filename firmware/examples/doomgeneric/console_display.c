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
#include <string.h>

// STATUS advertises support for panel-only posted PRESENT writes.
enum
{
    HAS_PANEL_ONLY = 1 << 2,
    PRESENT_PANEL_ONLY = 1
};
static uint8_t destination[6];
static uint32_t session;
static enum
{
    PANEL,
    CONFIGURE,
    MIRROR,
    DISABLED
} output;

void stream_attach(const uint8_t peer[6], uint32_t token)
{
    // A viewer may join during a local frame. Defer header writes until
    // the next idle PRESENT so neither the handshake nor the game waits.
    memcpy(destination, peer, sizeof(destination));
    session = token;
    output = CONFIGURE;
}

void stream_detach(bool keep_panel)
{
    output = keep_panel ? PANEL : DISABLED;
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
    if (output == DISABLED)
        return;
    uint32_t status = lcd[LCD_STATUS];
    if (!(status & LCD_IDLE))
        return;
    if (output == CONFIGURE)
    {
        scanout_headers(lcd + LCD_CONFIG, destination, rd32_ethernet_address(),
                        CONFIG_NETINIT_IPADDR, STREAM_PEER, STREAM_VIDEO,
                        session);
        output = MIRROR;
    }
    // Older FPGA images always transmit, even without valid headers.
    if (output == MIRROR || (status & HAS_PANEL_ONLY))
        lcd[LCD_PRESENT] = output == MIRROR ? 0 : PRESENT_PANEL_ONLY;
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
