#pragma once

#include "protocol.h"
#include <stdbool.h>
#include <string.h>

/* A press toggles a bit. A tap between tics survives both coalescing and
 * packet loss. Repeated state repairs a lost release. Motion is cumulative. */
struct stream_controls
{
    uint32_t held, toggles, yaw;
};

static inline void stream_encode(uint8_t *p, uint32_t session,
                                 uint32_t sequence,
                                 const struct stream_controls *state)
{
    memcpy(p, "INP1", 4);
    stream_write32(p + 4, session);
    stream_write32(p + 8, sequence);
    stream_write32(p + 12, state->held);
    stream_write32(p + 16, state->toggles);
    stream_write32(p + 20, state->yaw);
}

struct stream_receiver
{
    uint32_t session, sequence, taps, previous_yaw;
    struct stream_controls state;
    bool started;
};

static inline bool stream_receive(struct stream_receiver *r, const uint8_t *p,
                                  size_t size)
{
    if (size != STREAM_INPUT_SIZE || memcmp(p, "INP1", 4) ||
        stream_read32(p + 4) != r->session)
        return false;
    uint32_t sequence = stream_read32(p + 8);
    if (r->started && !stream_newer(sequence, r->sequence))
        return false;
    uint32_t held = stream_read32(p + 12);
    uint32_t toggles = stream_read32(p + 16);
    if ((held | toggles) >> STREAM_KEY_COUNT)
        return false;
    r->started = true;
    r->sequence = sequence;
    r->state.held = held;
    r->taps |= toggles ^ r->state.toggles;
    r->state.toggles = toggles;
    r->state.yaw = stream_read32(p + 20);
    return true;
}

static inline uint32_t stream_sample(struct stream_receiver *r, int *yaw)
{
    uint32_t keys = r->state.held | r->taps;
    r->taps = 0;
    int32_t delta = (int32_t)(r->state.yaw - r->previous_yaw);
    r->previous_yaw = r->state.yaw;
    *yaw = delta > 512 ? 512 : delta < -512 ? -512 : delta;
    return keys;
}
