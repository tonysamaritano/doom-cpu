/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include "input.h"

struct console_peer
{
    struct stream_receiver receiver;
#ifdef TBT_LAUNCHER
    uint32_t blocked;
#endif
};

static inline bool peer_receive(struct console_peer *peer,
                                const uint8_t *packet, size_t bytes)
{
    struct stream_receiver *r = &peer->receiver;
#ifdef TBT_LAUNCHER
    bool first = !r->started;
#endif
    if (!stream_receive(r, packet, bytes))
        return false;
#ifdef TBT_LAUNCHER
    // A new viewer supplies a baseline. Ignore accumulated presses and
    // motion, and require a release of each key held across the handoff.
    if (first)
    {
        peer->blocked = r->state.held;
        r->taps = 0;
        r->previous_yaw = r->state.yaw;
    }
    r->taps &= ~peer->blocked;
    peer->blocked &= r->state.held;
#endif
    return true;
}

static inline uint32_t peer_sample(struct console_peer *peer, int *yaw)
{
    uint32_t keys = stream_sample(&peer->receiver, yaw);
#ifdef TBT_LAUNCHER
    keys &= ~peer->blocked;
#endif
    return keys;
}
