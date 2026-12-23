# SPI and transmit DMA

For the Arty A7 hardware display, see the [snapshot and LCD transmitter](arty-a7-lcd.md#data-path). That design shares the [byte shifter](../../rtl/peripherals/spi/spi_byte.v) with SPI0 and uses its own framebuffer reader.

The `rd32im-doom` profile enables one SPI master, one DMA channel, and UART0. Firmware gets `SPI0_BASE`, `DMA0_BASE`, `UART0_BASE`, and `SRAM0_BASE` from the SoC manifest through `soc.inc`. The base profiles omit SPI and DMA.

## SPI0

SPI0 uses mode 0, eight bits, MSB first. It samples MISO on rising SCLK and changes MOSI on falling SCLK. The configured half-period of two system clocks gives SCLK = clk / 4. Set the instance parameter `HALF_PERIOD` to a positive integer when selecting a board clock. Board wrappers connect SCLK, MOSI, MISO, active-low CS and the LCD D/C pin.

| Byte offset from SPI0_BASE (0x40000010) | Read | Write |
|---|---|---|
| 0 · DATA | Last complete received byte, initially zero | Shift one byte; stall until the shifter is idle |
| 4 · STATUS | Bit 0 idle/ready, bit 1 busy | Ignored |
| 8 · CONTROL | Last control setting | Bit 0 selects the device (CS low); bit 1 sets D/C high for LCD data |
| 12 | Zero | Ignored |

Only lane 0 accesses these registers. A control write takes effect when the shifter is idle, so CS and D/C persist across bytes and CPU/DMA gaps. Firmware selects the device before sending and releases CS after the transaction. Each completed byte replaces the received byte. Reset discards an incomplete byte, releases CS, and drives SCLK and D/C low.

## DMA0

| Byte offset from DMA0_BASE (0x40000020) | Read | Write while idle |
|---|---|---|
| 0 · SOURCE | Current logical source byte address | SRAM byte address |
| 4 · DEST | Fixed destination register address | SPI0 DATA or UART0 DATA |
| 8 · COUNT | Bytes remaining | 32-bit transfer length in bytes |
| 12 · COMMAND/STATUS | Bit 0 busy, bit 1 done, bit 2 error | Write 1 to start, 3 to start with adjacent byte pairs swapped, or 4 to acknowledge done or error |
| 16 · WAIT/STATUS | Aligned word read waits until idle, then returns STATUS | Ignored |
| 20–31 | Zero | Ignored |

Use aligned word stores for SOURCE, DEST and COUNT. The command takes its low byte when lane 0 is enabled. Starting a transfer with any of bits 2–7 set reports an error. Programming writes while busy are ignored, including an acknowledgement on the cycle that accepts the final byte. An accepted start replaces the previous result. Zero length completes immediately for a supported command. A nonempty transfer must fit entirely in SRAM and target an enabled transmit register. Pair-swap also requires an even source address and length. Validation happens before the first read or peripheral write.

The DMA reads one aligned word at a time, waits for each byte to be accepted, then advances SOURCE and decrements COUNT. Ordinary transfers follow ascending memory addresses. Pair-swap sends the high byte of each little-endian RGB565 pixel first. For a 320×200 frame, program COUNT = 128000. Keep the source buffer stable until DONE. DONE means that the peripheral accepted the final byte. SPI STATUS indicates when the last bit has left the pin. Reset cancels outstanding DMA work and clears status.

DMA0 drives the CPU's external interrupt input high while DONE or ERROR is set. Firmware can poll STATUS, use WAIT/STATUS after foreground work, or enable interrupt delivery with bit 0 of the `interrupt_enable` CSR. An aligned word read of WAIT/STATUS holds its request until DMA is idle and returns one response with the sticky status. A read while already idle returns the current status, including zero if no pending result remains. Byte and halfword reads of WAIT/STATUS return zero immediately. Both STATUS reads preserve the result. An interrupt handler reads STATUS to identify the result and writes command 4 while idle to clear both result bits and deassert the interrupt before `tret`. Interrupt delivery waits for an issued WAIT/STATUS read to retire. The base SoC profiles hold the CPU's external interrupt input low.

For an LCD memory-write transaction:

1. Select the LCD in command mode. Write the controller's memory-write command to SPI DATA.
2. Switch D/C to data with CS still selected.
3. Program SOURCE to the back buffer, DEST to SPI0_BASE and COUNT to the frame size. Write COMMAND = 3 for high-byte-first pixels.
4. Run other work while DMA is busy. On DONE, release CS through CONTROL. This write waits for the last clock edge.

To send a byte buffer on UART, program the same three registers with DEST = UART0_BASE and write COMMAND = 1. Keep other software writers off the selected transmitter when the payload must remain contiguous.

## Arbitration and extension

The single-port SRAM gives priority to CPU data requests. DMA uses the cycles the CPU leaves free, including while the LSU waits for a reply. An ownership bit routes each SRAM response to its requester. Instruction fetch from ROM proceeds independently. The serial MMIO arbiter holds a stalled offer stable and alternates priority after each grant. CPU access to another serial register can wait behind a stalled transmit write.

The DMA engine only sees an SRAM read port, a destination-valid input and a ready/valid output byte stream. The SoC selects the destination and translates each accepted byte into an ordinary lane-0 MMIO write. To add another transmitter, decode its DATA address and connect its existing write backpressure in the SoC. The DMA transfer state machine stays the same.

A future receive channel can use the same SOURCE, DEST and COUNT descriptor layout with a new direction command. It needs a receive-valid handshake before consuming a peripheral byte and a masked SRAM write with acknowledgement before counting it as stored. Today's UART DATA read consumes RX state; polling that register speculatively would lose bytes.

## Verification

Build `spi-sim`, `tx-dma-sim`, and `tx-mmio-arbiter-sim`, then run `ctest --preset default -R '^(spi|dma)[.]'` for block and coverage regressions. The `check-firmware` interpreter gate checks the complete 128,000-byte transfer at the LCD and the DMA completion message at UART TX. The `check-rtl-firmware` gate checks the SPI and UART pins against the same firmware. The fixture transmits a deterministic RGB565-sized pattern and checks CPU access to another SRAM word throughout the transfer.

Both firmware gates run a DMA interrupt fixture that checks trap entry during foreground computation, acknowledgement at DMA0, and return to the foreground code. The fixture also checks WAIT/STATUS with a busy channel, a rejected transfer, and an idle channel with no pending result. The concurrent interrupt must observe the retired WAIT result and resume at the next instruction.
