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

#ifdef TBT_LAUNCHER
// Retain the sequence watermark, but discard every menu action. Held keys
// require a release and mouse movement starts from the current position.
static inline void peer_baseline(struct console_peer *peer)
{
    peer->blocked = peer->receiver.state.held;
    peer->receiver.taps = 0;
    peer->receiver.previous_yaw = peer->receiver.state.yaw;
}

// A level load may carry continuous keys across the reset, but never
// unblock a press that predates the current session.
static inline void peer_rebase(struct console_peer *peer, uint32_t preserve)
{
    uint32_t blocked = peer->blocked;
    peer_baseline(peer);
    peer->blocked = blocked | (peer->blocked & ~preserve);
}
#endif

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
        peer_baseline(peer);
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
