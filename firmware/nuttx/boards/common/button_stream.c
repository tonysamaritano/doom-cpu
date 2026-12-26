#include "button_stream.h"

void button_stream_sample(struct button_stream *s, uint16_t raw, uint64_t now,
                          uint64_t min_gap)
{
    /* A return to the held level cancels just that bit. A burst of late
     * ticks must neither confirm early nor move the first sample forward. */
    uint16_t different = raw ^ s->current.held;
    s->pending &= different;
    uint16_t confirmed = 0;
    for (unsigned i = 0; different; ++i, different >>= 1)
    {
        if (!(different & 1))
            continue;
        uint16_t bit = 1u << i;
        if (!(s->pending & bit))
        {
            s->since[i] = now;
            s->pending |= bit;
        }
        else if (now - s->since[i] >= min_gap)
            confirmed |= bit;
    }
    if (!confirmed)
        return;

    s->pending &= ~confirmed;
    s->current.held ^= confirmed;
    s->current.at = now;
    if (s->depth == BUTTON_CAPACITY)
    {
        /* Keep tracking levels. Only the consumer can end this loss. */
        s->lost = true;
        return;
    }
    s->queue[(s->head + s->depth) % BUTTON_CAPACITY] = s->current;
    if (++s->depth > s->peak)
        s->peak = s->depth;
}

uint16_t button_stream_flush(struct button_stream *s)
{
    s->depth = 0;
    if (s->lost)
    {
        ++s->resyncs;
        s->lost = false;
    }
    return s->current.held;
}

enum button_result button_stream_take(struct button_stream *s,
                                      struct button_sample *sample)
{
    if (s->lost)
    {
        *sample = s->current;
        button_stream_flush(s);
        return BUTTON_RESYNC;
    }
    if (!s->depth)
        return BUTTON_EMPTY;
    *sample = s->queue[s->head];
    s->head = (s->head + 1) % BUTTON_CAPACITY;
    --s->depth;
    return BUTTON_CHANGE;
}
