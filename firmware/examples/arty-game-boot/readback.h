#ifndef DOOM_CPU_ARTY_GAME_READBACK_H
#define DOOM_CPU_ARTY_GAME_READBACK_H

#include "console.h"

/* Both DDR guests finish before serving the immutable 320x200 frame. */
static _Noreturn void serve_frame(const char *marker,
                                  const volatile uint8_t *frame)
{
    const volatile uint32_t *perf =
        (const volatile uint32_t *)(uintptr_t)PERF_BASE;
    (void)perf[0]; /* Freeze counters before any UART traffic. */
    send_line(marker);
    for (;;)
    {
        uint8_t command = receive_byte();
        if (command == '?')
            send_line(marker);
        else if (command == 'm')
            for (unsigned i = 0; i < 8; ++i)
            {
                uint32_t value = perf[i];
                for (unsigned shift = 0; shift < 32; shift += 8)
                    send_byte(value >> shift);
            }
        else if (command == 'r')
            for (unsigned i = 0; i < 64000; ++i)
                send_byte(frame[i]);
    }
}

#endif
