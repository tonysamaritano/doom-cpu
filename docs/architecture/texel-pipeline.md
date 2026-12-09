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

## TP1 wall and visplane setup

The `rd32imd-tp1-index-bench` profile installs TP1 at `0x40000040` with a
64-byte window. The first eight registers accept the TP0 interface. The CPU
retains BSP traversal, wall clipping, visplane construction and painter order.
It can submit the next wall, plane or legacy sprite command as soon as its
inputs are ready. Each submission joins the same ordered stream. The setup
unit computes pixel commands while the pixel engine draws earlier work.

| Offset | Write register | Payload |
|---|---|---|
| `0x20` | `PLANE_GO` | Aligned SRAM address of a 16-word plane descriptor |
| `0x24` | `WALL_CONTEXT_BEGIN` | Open a context bank and restart its word index |
| `0x28` | `WALL_CONTEXT_DATA` | Next of eleven context words |
| `0x2c` | `WALL_GEOMETRY` | x in bits 8–0, inclusive low and high y in 16–9 and 24–17, tier in 26–25, resident flag in 27, log₂ directory size in 31–28 |
| `0x30` | `WALL_SCALE` | Nonzero unsigned wall scale |
| `0x34` | `WALL_GO` | Absolute staged column address or resident directory address |
| `0x38` | `CONTROL` | Write 1 to queue a plane row-cache key clear |
| `0x3c` | Reserved | Access fault |

Plane descriptor words, in order, are framebuffer, flat source, top and bottom
byte arrays indexed from x=0, packed range (`minx | maxx << 9`), absolute
height relative to the view, view x, view y, view angle, base x scale, base y
scale, y slope, distance scale, x-to-view-angle table, fine sine table, and
lighting. The light word points to 128 colormap addresses or holds a fixed
colormap address tagged with bit 0. A covered column has inclusive bounds
within 0–199. A top value above its bottom marks an empty column. The setup
unit closes open spans at the right edge. Its 200 cached rows hold distance
and steps for a plane height. Clearing their keys each view retains the values
Doom uses on a zero-height hit.

Wall context words, in order, are framebuffer, center y, x-to-view-angle
table, fine tangent table, wall offset, distance, center angle, 48-entry
light table, and middle, top and bottom texture midpoints. Tiers 1, 2 and 3
select those midpoints. Resident mode looks up the wrapped texture column in
a directory of absolute source addresses. Staged mode takes the supplied
source directly. Both compute the reciprocal step, initial texture position,
lighting and destination in hardware.

STATUS busy covers setup, waiting commands and pixel drain. The queue count
saturates at 15. Firmware keeps SRAM descriptors, tables, texture bytes and
colormaps valid until idle. It fences before recycling those objects or
accessing framebuffer bytes with an ordering dependency. Queue backpressure
can hold a GO store. Both wall context banks being referenced can hold a
context BEGIN. Unsupported MMIO accesses fault. A malformed command sets the
sticky status error. Valid pixel commands already emitted by that plane drain
in order. The interpreter executes the same commands synchronously.

Build `texel-pipeline-v1-sim` and `texel-pipeline-v1-proof` for block-level
verification. `check-doom-index-rd32imd-tp1` runs the gameplay check.
`benchmark-doom-index-rd32imd-tp1` compares 40 rendered frames against native
Doom and reports combined busy, pixel busy, setup busy, fence waits, submit
stalls and SRAM grants. Setup busy includes commands waiting in the setup FIFO.
Pixel busy covers the pixel engine and its queue. A cycle can count toward
both counters. Combined busy counts that cycle once.

### Measured on indexed DEMO1

The one-cycle ROM/SRAM RTL benchmark compares 40 frame hashes with native
Doom. Frames 2–40 give these means with the same RD32IMD core.

| Per-frame measurement | TP0 | TP1 |
|---|---:|---:|
| CPU clocks | 765,506 | 440,551 |
| Retired instructions | 496,024 | 277,616 |
| Pixel engine busy / frame clocks | 15.11% | 23.78% |
| Either setup or pixel engine busy / frame clocks | 15.11% | 26.75% |
| Fence wait clocks | 0 | 28,569 |
| Submission stall clocks | 0 | 20,898 |

The TP1 setup path and pixel engine were simultaneously busy for 59,098 clocks
per frame. A legacy TP0 ROM on the TP1 board reproduces the TP0 frame timings.
Nangate45 mapped area for the standalone peripheral rose from 20,169 to
94,000 µm², including two 64×32 SRAM banks on TP0 and fourteen on TP1.
These are cycle and mapped-area measurements. Wall-clock throughput on a
physical device also depends on its achieved clock frequency.
