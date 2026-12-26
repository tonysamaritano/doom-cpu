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

bool console_drain_tp1(const volatile uint32_t *status)
{
    /* Exit may already be running I_Error. Do not recurse through tp_fence
     * or depend on a scheduler tick. Allow one game tic for posted jobs. */
    const uint32_t start = timer_word(IRQ_TIMER_COUNT_LO);
    for (uint32_t now = start;; now = timer_word(IRQ_TIMER_COUNT_LO))
    {
        uint32_t state = *status;
        if (!(state & TEXEL_PIPELINE_V1_STATUS_BUSY))
            return !(state & TEXEL_PIPELINE_V1_STATUS_ERROR);
        /* Only a busy sample taken after the deadline can time out.
         * A preemption between two reads can span the whole interval. */
        if (now - start >= IRQ_TIMER_HZ / TICRATE)
            return false;
    }
}
