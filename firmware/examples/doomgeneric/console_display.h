/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "texel_pipeline_v1_regs.h"

#if defined(ARTY_STREAM) || defined(TBT_LAUNCHER)
void stream_attach(const uint8_t peer[6], uint32_t session);
void stream_detach(bool keep_panel);
#endif

/* The status read orders all earlier writes through the graphics bridge. */
bool console_drain_tp1(const volatile uint32_t *status);

static inline bool console_poll_tp1(const volatile uint32_t *status,
                                    uint32_t (*count)(void), uint32_t limit)
{
    const uint32_t start = count();
    for (uint32_t now = start;; now = count())
    {
        uint32_t state = *status;
        if (!(state & TEXEL_PIPELINE_V1_STATUS_BUSY))
            return !(state & TEXEL_PIPELINE_V1_STATUS_ERROR);
        /* Only a busy sample taken after the deadline can time out.
         * A preemption between two reads can span the whole interval. */
        if (now - start >= limit)
            return false;
    }
}
