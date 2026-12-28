/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include "buttons.h"

#ifdef ARTY_LCD
#include "../arty-game-boot/lcd.h"
#endif

#ifdef TBT_LAUNCHER
#include "foreground.h"
#include "supervisor.h"

static inline bool game_claim(bool (*drain)(void))
{
    return foreground_game(drain);
}
static inline bool game_release(bool (*drain)(void))
{
    (void)drain;
    return foreground_release();
}
static inline void game_palette(const uint8_t *colors)
{
    foreground_palette(GAME, colors);
}
static inline void game_present(bool mirror)
{
    foreground_present(GAME, mirror);
}
static inline bool game_quitting(void)
{
    return session_quitting();
}
// The launcher still needs the timer hook after the child exits.
static inline bool game_stop_sampling(void)
{
    return false;
}
static inline enum button_result game_take(struct button_sample *sample)
{
    return foreground_take(GAME, sample);
}
static inline struct button_sample game_sync(void)
{
    return foreground_sync(GAME);
}
#else
// Standalone games own the console until exit.
static inline bool game_claim(bool (*drain)(void))
{
    (void)drain;
    return true;
}
static inline bool game_release(bool (*drain)(void))
{
    return drain();
}
#ifdef ARTY_LCD
static inline void game_palette(const uint8_t *colors)
{
    lcd_set_palette(colors);
}
static inline void game_present(bool mirror)
{
    lcd[LCD_PRESENT] = mirror ? 0 : LCD_PRESENT_PANEL_ONLY;
}
#endif
static inline bool game_quitting(void)
{
    return false;
}
static inline bool game_stop_sampling(void)
{
    rd32_buttons_stop();
    return true;
}
static inline enum button_result game_take(struct button_sample *sample)
{
    return rd32_buttons_take(sample);
}
static inline struct button_sample game_sync(void)
{
    return rd32_buttons_flush();
}
#endif
