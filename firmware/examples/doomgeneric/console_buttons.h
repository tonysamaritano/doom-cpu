/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include "console_game.h"

/* Start once per game. A level load must preserve the session counters. */
void console_buttons_start(struct console_game *game, uint32_t hz);
unsigned console_button_losses(void);

/* Flush the final batch before reporting losses through end of play. */
unsigned console_buttons_finish(void);
