/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_display.h"
#include "doom_tp1.h"
#include "doomgeneric.h"
#include "i_timer.h"
#include "irq_timer.h"
#ifdef ARTY_LCD
#include "../arty-game-boot/lcd.h"
#include "console_port.h"
#include "i_video.h"
#ifdef ARTY_STREAM
#include "ethernet.h"
#include "protocol.h"
#include "rd32_display.h"
#include <nuttx/config.h>
#include <string.h>

#ifndef TBT_LAUNCHER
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
#endif

void I_SetPalette(byte *palette)
{
    game_palette(palette);
}
#endif

void DG_DrawFrame(void)
{
    tp_fence();
#ifdef TBT_LAUNCHER
    home_drawn();
    if (rd32_panel_idle(rd32_panel_status()))
        foreground_present(GAME);
#elif defined(ARTY_STREAM)
    if (output == DISABLED)
        return;
    uint32_t status = rd32_panel_status();
    if (!(status & LCD_IDLE))
        return;
    if (output == CONFIGURE)
    {
        game_stream(destination, rd32_ethernet_address(), CONFIG_NETINIT_IPADDR,
                    STREAM_PEER, STREAM_VIDEO, session);
        output = MIRROR;
    }
    // Older FPGA images always transmit, even without valid headers.
    if (output == MIRROR || (status & LCD_HAS_PANEL_ONLY))
        game_present(output == MIRROR);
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
