#ifndef DOOM_CPU_ARTY_E1M1_BOOT_CONSOLE_H
#define DOOM_CPU_ARTY_E1M1_BOOT_CONSOLE_H

#include "soc.h"
#include <stdint.h>

static volatile uint8_t *const uart = (volatile uint8_t *)(uintptr_t)UART0_BASE;

static void send_byte(uint8_t value)
{
    while (!(uart[4] & 1))
        ;
    uart[0] = value;
}

static void send_line(const char *message)
{
    while (*message)
        send_byte(*message++);
    send_byte('\n');
}

static uint8_t receive_byte(void)
{
    for (;;)
    {
        uint8_t status = uart[4];
        if (status & 12)
        {
            /* Overrun or framing error. Never interpret a partial image
             * as commands. The host must reset the board to restart. */
            send_byte('!');
            for (;;)
                ;
        }
        if (status & 2)
            return uart[0];
    }
}

#endif
