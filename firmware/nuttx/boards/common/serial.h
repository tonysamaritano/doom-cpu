#pragma once

#include <rd32_soc.h>
#include <stdbool.h>
#include <stdint.h>

void rd32_serial_capture(void);
int rd32_serial_register(void);

// Allow one 8N1 character in the shifter and one waiting. Unsigned
// subtraction keeps the bound valid across a COUNT_LO rollover.
static inline bool rd32_tx_elapsed(uint32_t sent, uint32_t now)
{
    return now - sent >= 20 * IRQ_UART_CLKS_PER_BIT;
}
