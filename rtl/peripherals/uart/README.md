# UART

The synthesizable `uart` block has independent 8N1 transmit and receive paths, idle high and LSB first. Set `CLKS_PER_BIT` to the nearest integer to clock frequency divided by baud rate (minimum 4, default 16). RX synchronizes the input through two flip-flops and samples the center of each bit.

The bus uses the [data-port handshake](../../../docs/architecture/memory.md). External address decode drives `req_valid` only for this UART and connects address bit 2 to `req_word`. Only byte lane 0 accesses the registers. Every accepted access receives one response on the following cycle.

| Offset | Read | Write |
|---|---|---|
| 0, DATA | Read and consume the oldest received byte, or return zero if empty. | Enqueue the low byte. A full TX queue stalls the request. |
| 4, STATUS | Bit 0 TX ready, bit 1 RX valid, bit 2 RX overrun, bit 3 framing error, bit 4 TX idle when `TX_DEPTH > 1`. | Write ones to bits 2 or 3 to clear those errors. |

Set `RX_DEPTH` to a power of two in bytes. The default holds one byte. A full queue drops the incoming byte and sets overrun. A simultaneous read makes room, returns the oldest byte and keeps the arrival. A read of an empty queue returns zero even if a byte arrives on that edge. A low stop bit discards the frame and sets framing error. A new error wins over a simultaneous clear.

The [UART manifest](../../../cmake/designs/Uart.cmake) assigns STATUS bits in list order and generates the RTL indices and software masks. Keep `TX_READY` at bit 0 and `RX_VALID` at bit 1 because [bare transmit](../../../firmware/platforms/rd32i-base/uart_tx_byte.S), [echo](../../../firmware/examples/uart-echo/console.inc) and [pixel commands](../../../firmware/examples/arty-pixels/main.S) read those bits directly. The [console view](../../../cmake/designs/ArtyGameMap.cmake) exports the masks as `IRQ_UART_*` in `soc.h` and `soc.inc`.

`rx_available` and `tx_ready` follow the corresponding STATUS flags. `rx_error` reports either error. Reset suppresses requests, replies and interrupts. Its rising clock edge empties both directions, clears errors and returns TX to idle.

`rx_irq` follows `rx_available` by default. Set `RX_TRIGGER` between 1 and `RX_DEPTH` to interrupt when that many bytes are queued. A shorter nonempty batch interrupts two character times after the last enqueue. Reads never restart this timeout. Even if each arrival just beats the timeout, a pending byte waits at most `(RX_TRIGGER - 1) × 20 × CLKS_PER_BIT` clocks for an interrupt unless software reads data or resets the UART. Errors still signal immediately.

`TX_DEPTH` is a power of two and includes the holding register. A full queue accepts another byte one clock after transferring its front byte to the shifter. `tx_irq` asserts when at most `TX_TRIGGER` bytes remain queued. Set the trigger below the depth and mask the interrupt when there is nothing to send. The defaults of one byte and trigger zero preserve the original TX ready interrupt and keep STATUS bit 4 zero.

With a deeper queue, wait for bit 4 before reset or handoff. It asserts only after the queue empties and the last stop bit finishes. Resetting a 32-byte queue during a transmission can discard 33 bytes including the one in the shifter.

The [serial tests](../../../tests/rtl/uart/uart_test.cpp) drive real bit sequences. The [transition proof](../../../tests/rtl/uart/uart_properties.svh) checks status, error precedence, interrupt timing, TX drain and bus responses. Both directions use the [byte queue](uart_byte_queue.v), which keeps the oldest byte in a register. Its [ordering proof](../../../tests/rtl/uart/uart_byte_queue_properties.svh) checks each connected instance for underflow and overflow.
