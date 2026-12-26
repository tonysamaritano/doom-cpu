/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "buttons.h"
#include "console_display.h"
#include "console_game.h"
#include "i_system.h"
#include "irq_timer.h"
#include "texel_pipeline_v1.h"

#include <stdlib.h>

int __real_doom_run(void);
void __real_I_StartFrame(void);
void __real_console_advance(struct console_game *game, uint64_t now);
void __real_R_DrawMasked(void);
bool __real_console_drain_tp1(const volatile uint32_t *status);

static bool abort_draw;
static volatile uint32_t stuck;

/* The held key must have qualified while the shell owned the terminal.
 * Taking its transition leaves the current level for the game's flush. */
int __wrap_doom_run(void)
{
    struct button_sample sample;
    if (rd32_buttons_take(&sample) != BUTTON_CHANGE)
        I_Error("No change at launch");
    if (sample.held == (1u << BUTTON_MENU))
        I_Error("Test error during startup");
    /* The shell must report failure solely because the release failed. */
    if (sample.held == (1u << BUTTON_FIRE))
        stuck = TEXEL_PIPELINE_V1_STATUS_BUSY;
    if (sample.held == (1u << BUTTON_MAP))
        stuck = TEXEL_PIPELINE_V1_STATUS_ERROR;
    if (stuck)
        return EXIT_SUCCESS;
    abort_draw = sample.held == (1u << BUTTON_USE);
    if (!abort_draw && sample.held != (1u << BUTTON_FORWARD))
        I_Error("Wrong key at launch");
    return __real_doom_run();
}

bool __wrap_console_drain_tp1(const volatile uint32_t *status)
{
    return __real_console_drain_tp1(stuck ? &stuck : status);
}

/* Exit without a diagnostic that would give the renderer time to drain.
 * All source and destination bytes stay in graphics SRAM. */
void __wrap_R_DrawMasked(void)
{
    static unsigned draws;
    if (abort_draw && ++draws == 3)
    {
        uint8_t *ram = (uint8_t *)(uintptr_t)GRAPHICS_BASE;
        for (unsigned i = 0; i < 12; ++i)
            tp_span(ram + 320 * i, 319, 0, 0, ram + 65536, ram + 69632);
        exit(EXIT_FAILURE);
    }
    __real_R_DrawMasked();
}

/* Hold the first frame just over one 35 Hz period with input live.
 * Only console_wait may yield to the shell before the first command. */
void __wrap_I_StartFrame(void)
{
    __real_I_StartFrame();
    if (abort_draw)
        return;
    uint64_t late = timer_ticks() + IRQ_TIMER_HZ / 32;
    while (!tic_due(late, timer_ticks()))
        ;
}

void __wrap_console_advance(struct console_game *game, uint64_t now)
{
    __real_console_advance(game, now);
    if (abort_draw)
        return;
    if (game->tics != 1 || game->delivered != (1u << BUTTON_FORWARD))
        I_Error("Missing held movement");
    I_Error("Test error during play");
}
