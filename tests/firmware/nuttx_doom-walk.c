/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_buttons.h"
#include "doom_state.h"

#include <inttypes.h>
#include <stdlib.h>

void __real_console_buttons_start(struct console_game *game, uint32_t hz);
void __real_D_Display(void);
void __real_I_WaitVBL(int count);

static const struct console_game *session;
static struct doom_state samples[128];
static unsigned frames, epoch;

void __wrap_console_buttons_start(struct console_game *game, uint32_t hz)
{
    __real_console_buttons_start(game, hz);
    session = game;
    /* This script finishes before the low word wraps. */
    epoch = game->input.clock.deadline;
    samples[frames++] = capture_state(game);
}

void __wrap_D_Display(void)
{
    __real_D_Display();
    if (!session)
        return;
    if (frames == sizeof(samples) / sizeof(samples[0]))
        exit(2);
    samples[frames++] = capture_state(session);
}

void __wrap_I_WaitVBL(int count)
{
    /* Do not pace the game with UART writes. The last confirmation exits
     * inside TryRunTics, so its command has no corresponding picture. */
    if (session)
    {
        const struct console_input *input = &session->input;
        printf("Walk %u %u %" PRIu64 " %" PRIu64 " %" PRIu64 "\n", epoch,
               frames, input->losses, input->discarded, input->dropped_tics);
        for (unsigned i = 0; i < frames; ++i)
        {
            print_state(&samples[i]);
            putchar('\n');
        }
    }
    __real_I_WaitVBL(count);
}
