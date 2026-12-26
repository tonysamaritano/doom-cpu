/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "buttons.h"
#include "console_game.h"
#include "i_system.h"
#include "irq_timer.h"

int __real_doom_run(void);
void __real_I_StartFrame(void);
void __real_console_advance(struct console_game *game, uint64_t now);

/* The held key must have qualified while the shell owned the terminal.
 * Taking its transition leaves the current level for the game's flush. */
int __wrap_doom_run(void)
{
    struct button_sample sample;
    if (rd32_buttons_take(&sample) != BUTTON_CHANGE)
        I_Error("No change at launch");
    if (sample.held == (1u << BUTTON_MENU))
        I_Error("Test error during startup");
    if (sample.held != (1u << BUTTON_FORWARD))
        I_Error("Wrong key at launch");
    return __real_doom_run();
}

/* Hold the first frame just over one 35 Hz period with input live.
 * Only console_wait may yield to the shell before the first command. */
void __wrap_I_StartFrame(void)
{
    __real_I_StartFrame();
    uint64_t late = timer_ticks() + IRQ_TIMER_HZ / 32;
    while (!tic_due(late, timer_ticks()))
        ;
}

void __wrap_console_advance(struct console_game *game, uint64_t now)
{
    __real_console_advance(game, now);
    if (game->tics != 1 || game->delivered != (1u << BUTTON_FORWARD))
        I_Error("Missing held movement");
    I_Error("Test error during play");
}
