#pragma once

#include <stdbool.h>
#include <stdint.h>

enum
{
    BUTTON_CAPACITY = 256
};

struct button_sample
{
    uint64_t at;
    uint16_t held;
};

/* Zero-initialize once. The tick hook is the sole producer. The consumer
 * masks interrupts for one take or flush, never for the whole drain. */
struct button_stream
{
    uint64_t since[16];
    uint16_t pending;
    struct button_sample current;
    struct button_sample queue[BUTTON_CAPACITY];
    unsigned head, depth, peak, resyncs;
    bool lost;
};

enum button_result
{
    BUTTON_EMPTY,
    BUTTON_CHANGE,
    BUTTON_RESYNC
};

void button_stream_sample(struct button_stream *stream, uint16_t raw,
                          uint64_t now, uint64_t min_gap);
enum button_result button_stream_take(struct button_stream *stream,
                                      struct button_sample *sample);
uint16_t button_stream_flush(struct button_stream *stream);
