# UART

The synthesizable `uart` block has independent 8N1 transmit and receive paths, idle high and LSB first. Set `CLKS_PER_BIT` to the nearest integer to clock frequency divided by baud rate (minimum 4, default 16). RX synchronizes the input through two flip-flops and samples the center of each bit.

The bus uses the [data-port handshake](../../../docs/architecture/memory.md). External address decode drives `req_valid` only for this UART and connects address bit 2 to `req_word`. Only byte lane 0 accesses the registers. Every accepted access receives one response on the following cycle.

| Offset | Read | Write |
|---|---|---|
| 0, DATA | Read and consume the oldest received byte, or return zero if empty. | Enqueue the low byte. A full TX holding register stalls the request. |
| 4, STATUS | Bit 0 TX ready, bit 1 RX valid, bit 2 RX overrun, bit 3 framing error. | Write ones to bits 2 or 3 to clear those errors. |

Set `RX_DEPTH` to a power of two in bytes. The default holds one byte. A full queue drops the incoming byte and sets overrun. A simultaneous read makes room, returns the oldest byte and keeps the arrival. A read of an empty queue returns zero even if a byte arrives on that edge. A low stop bit discards the frame and sets framing error. A new error wins over a simultaneous clear.

The raw levels follow STATUS directly. `rx_available` is bit 1, `tx_ready` is bit 0 and `rx_error` is the OR of bits 2 and 3. Mask TX ready when there is nothing to send. Reset suppresses requests, replies and interrupts. Its rising clock edge empties both directions, clears errors and returns TX to idle.

`rx_irq` follows `rx_available` by default. Set `RX_TRIGGER` between 1 and `RX_DEPTH` to interrupt when that many bytes are queued. A shorter nonempty batch interrupts two character times after the last enqueue. Reads never restart this timeout. Even if each arrival just beats the timeout, a pending byte waits at most `(RX_TRIGGER - 1) × 20 × CLKS_PER_BIT` clocks for an interrupt unless software reads data or resets the UART. Errors still signal immediately.

The [serial tests](../../../tests/rtl/uart/uart_test.cpp) drive real bit sequences. The [transition proof](../../../tests/rtl/uart/uart_properties.svh) checks status, error precedence, interrupt timing and bus responses. The [byte queue](uart_byte_queue.v) keeps the oldest byte in a register. Its [ordering proof](../../../tests/rtl/uart/uart_byte_queue_properties.svh) runs inside the UART and checks that the caller never underflows or overflows the queue.
