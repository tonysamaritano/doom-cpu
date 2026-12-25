#ifndef DOOM_CPU_ARTY_GAME_READBACK_H
#define DOOM_CPU_ARTY_GAME_READBACK_H

#include "console.h"

static const volatile uint32_t *const perf =
    (const volatile uint32_t *)(uintptr_t)PERF_BASE;

static void send_word(uint32_t value)
{
    for (unsigned shift = 0; shift < 32; shift += 8)
        send_byte(value >> shift);
}

static inline void readback_command(uint8_t command, const char *marker,
                                    const volatile uint8_t *frame,
                                    const uint32_t *samples, unsigned count,
                                    uint32_t clocks)
{
    if (command == '?')
        send_line(marker);
    else if (command == 'm')
    {
        send_word(clocks);
        for (unsigned i = 1; i < 8; ++i)
            send_word(perf[i]);
    }
    else if (command == 't' && samples)
    {
        send_byte('C');
        send_byte('L');
        send_byte('K');
        send_byte(count);
        send_byte(count >> 8);
        for (unsigned i = 0; i < count; ++i)
            send_word(samples[i]);
    }
    else if (command == 'r')
        for (unsigned i = 0; i < 64000; ++i)
            send_byte(frame[i]);
}

/* The guest finishes before serving the immutable 320x200 frame. */
static _Noreturn void serve_frame_with_clocks(const char *marker,
                                              const volatile uint8_t *frame,
                                              const uint32_t *samples,
                                              unsigned count)
{
    /* Only word zero takes a snapshot. Preserve it across host requests. */
    uint32_t clocks = perf[0];
    send_line(marker);
    for (;;)
        readback_command(receive_byte(), marker, frame, samples, count, clocks);
}

static inline _Noreturn void serve_frame(const char *marker,
                                         const volatile uint8_t *frame)
{
    serve_frame_with_clocks(marker, frame, 0, 0);
}

#endif
