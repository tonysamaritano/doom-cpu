# UART

The synthesizable `uart` block has independent 8N1 transmit and receive paths, idle high and LSB first. Set `CLKS_PER_BIT` to the nearest integer to clock frequency divided by baud rate (minimum 4, default 16). RX synchronizes the input through two flip-flops and samples the center of each bit.

The bus uses the [data-port handshake](../../../docs/architecture/memory.md). External address decode drives `req_valid` only for this UART and connects address bit 2 to `req_word`. Only byte lane 0 accesses the registers. Every accepted access receives one response on the following cycle.

| Offset | Read | Write |
|---|---|---|
| 0, DATA | Read and consume the oldest received byte, or return zero if empty. | Enqueue the low byte. A full TX holding register stalls the request. |
| 4, STATUS | Bit 0 TX ready, bit 1 RX valid, bit 2 RX overrun, bit 3 framing error. | Write ones to bits 2 or 3 to clear those errors. |

RX preserves the oldest unread byte on overrun. If a read and a new byte coincide, the read returns the old byte and the new one stays buffered. A low stop bit discards that frame and sets framing error. A new error wins over a simultaneous clear. Synchronous active-high reset empties both directions, cancels the response, clears errors, and returns TX to idle.
