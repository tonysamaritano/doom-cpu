# Texel pipeline

The texel pipeline is an MMIO peripheral that draws texture-mapped pixels into SRAM. Each command carries its destination, texture and colormap addresses, a sample position and step, and a pixel count. The SoC gives the CPU first priority on SRAM, followed by TX DMA and the texel pipeline.

## Commands

Each command writes `COUNT + 1` pixels, including one pixel when `COUNT` is zero. With the default parameters, compute each pixel as follows.

| Command | Texture byte index | Position update | Destination update |
|---|---|---|---|
| Span | `((POS >> 4) & 0x0fc0) \| (POS >> 26)` | `POS += STEP` | `DEST += 1` |
| Column | `(POS >> 16) & 127` | `POS += STEP` | `DEST += STRIDE` |

Read the texture byte at `SOURCE + index`, use its unsigned value as an index into the colormap, and store the selected colormap byte at `DEST`. Sample using the current position and destination before advancing either one. Position and step use 32-bit arithmetic modulo 2³², with logical right shifts. The parameter defaults are `SPAN_TILE_BITS = 6` for a 64 × 64 tile, `COLUMN_WRAP_BITS = 7` for a 128-byte column, and `STRIDE = 320` bytes.

## Register map

The `tp0` instance uses a 32-byte-aligned, 32-byte window at byte address `0x40000040`. Offsets are byte offsets from the instance base. The adapter accepts naturally aligned 32-bit accesses with all four byte lanes selected and the directions listed below. Unsupported accesses that reach the MMIO adapter receive the SoC's normal access-fault response without changing any peripheral state.

| Offset | Register | Access | Meaning |
|---|---|---|---|
| `0x00` | `DEST` | Write | First destination byte address |
| `0x04` | `COUNT` | Write | Number of pixels minus one |
| `0x08` | `POS` | Write | Packed span position or column fraction |
| `0x0c` | `STEP` | Write | Packed span step or column fraction step |
| `0x10` | `SOURCE` | Write | Texture base byte address |
| `0x14` | `SPAN_GO` | Write | Colormap base byte address. Submits a span. |
| `0x18` | `COLUMN_GO` | Write | Colormap base byte address. Submits a column. |
| `0x1c` | `STATUS` | Read/write | Bit 0 is busy, bits 4:1 are the number of queued commands, and bit 8 is sticky error. Write a one to bit 8 to clear it. Other bits read as zero and ignore writes. |

The C and Verilog register headers are generated from the same CMake register definitions. Firmware images get the selected SoC instance addresses and sizes through `soc.h` and `soc.inc`, which share the same profile symbols.

## Submission and completion

Field writes update shadow registers. An accepted GO snapshots those registers with the command type and the colormap address supplied by the store. The FIFO holds eight commands in addition to the active command. A full FIFO keeps GO unaccepted until registered queue state shows a free slot. Field writes and STATUS accesses remain available while work is pending.

Validate the address ranges at GO acceptance using inclusive byte endpoints. Calculate the endpoints without 32-bit wraparound.

- The destination interval is `[DEST, DEST + COUNT]` for a span and `[DEST, DEST + COUNT × STRIDE]` for a column. Column validation includes the bytes between the first and last pixel.
- The source interval starts at `SOURCE` and covers the complete texture used by the command. At the default parameter values it ends at `SOURCE + 4095` for a span or `SOURCE + 127` for a column.
- The colormap interval is `[cmap, cmap + 255]`. The colormap base must be aligned to 256 bytes.

Each interval must fit wholly in the configured SRAM window. The destination interval must be disjoint from the command's own colormap interval. An invalid GO sets the sticky error bit and completes as an MMIO store without enqueuing a command or making any SRAM requests. The error bit stays set until a write-one-to-clear or shared reset, and subsequent valid commands can proceed.

Commands complete in GO order. STATUS reports busy whenever a command is active or the FIFO is nonempty. The FIFO level excludes the active command. Busy clears only after SRAM has accepted every pixel write from all accepted commands. Poll busy before reading or overwriting their destinations or using the results in another device. The functional interpreter completes each command during its GO store and therefore reports a busy bit and queue level of zero.

## SRAM and colormap coherence

The engine uses a two-entry least-recently-used cache of 256-byte colormaps. Each way has a synchronous 64 × 32 bank. An accepted hit reads the selected way and captures the byte lane. Its response is available on the following cycle and holds through backpressure. A miss captures the requested byte directly from the refill response, so the RAM output during a write can take any value. A miss refills a colormap with 64 aligned word reads. The engine allows at most one outstanding SRAM read and writes only the byte lanes for its output pixels. SRAM grants and read ownership follow the [memory interface contract](memory.md), including its registered-capacity rule.

For commands with disjoint source and destination intervals, the engine overlaps texture address issue, registered colormap lookup, and pixel output. Back-to-back SRAM reads each return on the following edge. This is a requirement on the SRAM, stricter than the [memory interface contract](memory.md), which allows a response on any later edge: the engine matches a texture reply to its read by timing and does not wait for `sram_rsp_valid`. Connecting tp0 to a variable-latency memory, such as DDR3 or a cache, first needs a reply buffer and registered read credits. The engine reserves room for each return before issuing the read. A pending output store has priority over a new texture read, and a previously stalled SRAM offer retains its address and payload until accepted. A cache miss pauses new texture reads during refill. If the source and destination intervals overlap, each pixel store reaches SRAM before the next texture read is issued. This applies to both spans and columns. The last store also drains before the next command begins.

With `COMBINE_SPANS = 1` (the default), adjacent outputs of one span may share an aligned, byte-masked word store. The engine buffers at most one word. It flushes at the end of the word or the end of the command and holds the address, mask and data until SRAM grants the store. Columns and spans whose destination interval overlaps their texture source use individual byte stores. Reset discards any buffered bytes still awaiting a grant. The `no-combine` simulation configuration disables grouping.

Every accepted SRAM write is snooped, including CPU and DMA writes and the texel pipeline's own writes to other maps. A write invalidates any cached colormap whose 256-byte interval contains a byte selected by the write mask. The next lookup for an invalidated map refills it from SRAM. A matching accepted write takes priority over a lookup or refill completion on the same edge. If the map was being refilled, discard the partial data, drain any outstanding reply, and retry the lookup. A pixel whose colormap value was already selected keeps that value. Firmware requires no cache-invalidation register or command.

Shared synchronous reset suppresses handshakes, clears the shadow registers, queue, active command, error bit and cached colormaps, and cancels refills and outstanding replies. Any pixel write SRAM accepted before reset remains performed.
