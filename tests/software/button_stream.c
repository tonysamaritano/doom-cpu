#include "button_stream.h"
#include <stdio.h>
#include <stdlib.h>

#define CHECK(condition)                                                       \
    do                                                                         \
    {                                                                          \
        if (!(condition))                                                      \
        {                                                                      \
            fprintf(stderr, "button stream line %d: %s\n", __LINE__,           \
                    #condition);                                               \
            exit(1);                                                           \
        }                                                                      \
    } while (0)

static void expect(struct button_stream *s, enum button_result result,
                   uint64_t at, uint16_t held)
{
    struct button_sample sample = {0};
    CHECK(button_stream_take(s, &sample) == result);
    if (result != BUTTON_EMPTY)
        CHECK(sample.at == at && sample.held == held);
}

static void qualify(void)
{
    struct button_stream s = {0};
    CHECK(button_stream_flush(&s) == 0);
    button_stream_sample(&s, 0x101, 0, 5);
    button_stream_sample(&s, 0x101, 0, 5);
    button_stream_sample(&s, 0x105, 4, 5);
    expect(&s, BUTTON_EMPTY, 0, 0);
    button_stream_sample(&s, 0x105, 5, 5);
    button_stream_sample(&s, 0x104, 8, 5);
    button_stream_sample(&s, 0x105, 9, 5);
    button_stream_sample(&s, 0x104, 10, 5);
    button_stream_sample(&s, 0x104, 14, 5);
    expect(&s, BUTTON_CHANGE, 5, 0x101);
    expect(&s, BUTTON_CHANGE, 9, 0x105);
    expect(&s, BUTTON_EMPTY, 0, 0);
    button_stream_sample(&s, 0x104, 15, 5);
    expect(&s, BUTTON_CHANGE, 15, 0x104);
    button_stream_sample(&s, 0x104, 35, 5);
    expect(&s, BUTTON_EMPTY, 0, 0);

    /* Discard history at a new epoch, retaining physical qualification. */
    button_stream_sample(&s, 0, UINT64_MAX - 8, 5);
    button_stream_sample(&s, 0x8000, UINT64_MAX - 3, 5);
    CHECK(button_stream_flush(&s) == 0);
    button_stream_sample(&s, 0x8000, 0, 5);
    expect(&s, BUTTON_EMPTY, 0, 0);
    button_stream_sample(&s, 0x8000, 1, 5);
    expect(&s, BUTTON_CHANGE, 1, 0x8000);
    CHECK(s.peak == 2 && !s.resyncs);
}

static void publish(struct button_stream *s, unsigned i)
{
    uint16_t mask = (i & 1) ? 0x101 : 0;
    button_stream_sample(s, mask, 2 * i - 1, 1);
    button_stream_sample(s, mask, 2 * i, 1);
}

static void queue(void)
{
    struct button_stream s = {0};
    unsigned next = 1;
    for (; next <= 256; ++next)
        publish(&s, next);
    CHECK(s.depth == 256 && s.peak == 256 && !s.lost);
    for (unsigned i = 1; i <= 1022; ++i)
    {
        expect(&s, BUTTON_CHANGE, 2 * i, (i & 1) ? 0x101 : 0);
        publish(&s, next++);
    }
    CHECK(!s.lost && !s.resyncs);
    publish(&s, next++);
    CHECK(s.lost);
    publish(&s, next++);
    publish(&s, next++);
    expect(&s, BUTTON_RESYNC, 2 * (next - 1), 0x101);
    CHECK(s.peak == 256 && s.depth == 0 && s.resyncs == 1 && !s.lost);
    expect(&s, BUTTON_EMPTY, 0, 0);
    publish(&s, next++);
    expect(&s, BUTTON_CHANGE, 2 * (next - 1), 0);
    for (unsigned i = 0; i < 257; ++i)
        publish(&s, next++);
    CHECK(button_stream_flush(&s) == 0x101);
    CHECK(button_stream_flush(&s) == 0x101 && s.resyncs == 2);
    expect(&s, BUTTON_EMPTY, 0, 0);
}

static void same_level_loss(void)
{
    struct button_stream s = {0};
    for (unsigned i = 1; i <= 256; ++i)
        publish(&s, i);
    CHECK(!s.lost && s.depth == 256);
    publish(&s, 257);
    CHECK(s.lost);
    publish(&s, 258);
    /* The consumer already has zero. The missing tap still counts. */
    expect(&s, BUTTON_RESYNC, 516, 0);
    expect(&s, BUTTON_EMPTY, 0, 0);
    CHECK(s.resyncs == 1);
}

/* An independent per-key model times each uninterrupted run of raw levels. */
static void compare(void)
{
    struct button_stream s = {0};
    uint64_t now = UINT64_MAX - 4096, start[9] = {0};
    uint16_t held = 0, prior = 0;
    uint32_t seed = 1;
    for (unsigned i = 0; i < 100000; ++i)
    {
        seed = seed * 1664525u + 1013904223u;
        now += (seed >> 16) & 7;
        uint16_t raw = seed >> 23;
        uint16_t old = held;
        for (unsigned key = 0; key < 9; ++key)
        {
            uint16_t bit = 1u << key;
            if ((raw ^ prior) & bit)
                start[key] = now;
            if (now - start[key] >= 5)
                held = (held & ~bit) | (raw & bit);
        }
        prior = raw;
        button_stream_sample(&s, raw, now, 5);
        if (old != held)
            expect(&s, BUTTON_CHANGE, now, held);
        expect(&s, BUTTON_EMPTY, 0, 0);
    }
}

int main(void)
{
    qualify();
    queue();
    same_level_loss();
    compare();
}
