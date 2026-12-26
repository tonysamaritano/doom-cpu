/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_display.h"
#include "doom_tp1.h"
#include "doomgeneric.h"
#include "i_timer.h"
#include "irq_timer.h"

void DG_DrawFrame(void)
{
    tp_fence();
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
