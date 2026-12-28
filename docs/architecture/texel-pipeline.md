# Texel pipeline

The texel pipeline draws texture-mapped pixels into SRAM. TP0 accepts spans and columns through MMIO. [TP1](#tp1-wall-and-visplane-setup) adds hardware setup for walls and planes and feeds the same pixel engine. Each pixel command carries its destination, texture and colormap addresses, a sample position and step, and a pixel count.

The [generic SoC](../../rtl/soc/risc_doom_soc.v) gives SRAM priority to the CPU, then TX DMA, then the texel pipeline. The [Arty game SoC](arty-a7-soc.md) has a separate graphics SRAM and a [posted command bridge](#arty-submission-and-ownership). Its CPU and TP1 run on different clocks.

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

The `rd32imd-tp1-index-bench` profile and the Arty game hardware install TP1 at `0x40000040` with a
64-byte window. The first eight registers accept the TP0 interface. The [firmware header](../../firmware/platforms/tp1/texel_pipeline_v1.h) defines the descriptor layout and submission helpers. The CPU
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

[TP1](../../rtl/peripherals/texel/texel_pipeline_v1.v) has eight setup queue entries and eight pixel queue entries. A legacy span or column can go straight to the pixel queue when setup is idle and its queue is empty. STATUS counts waiting entries across both queues, saturating at 15. The busy bit also covers active setup and pixel work. A zero queue count alone cannot establish completion.

Queue backpressure can stall a GO at the peripheral. A wall GO retains its selected context bank until setup finishes. BEGIN waits if both banks are in use. Textures and other SRAM objects can remain in use after a bank becomes available. Firmware preserves them until idle. The interpreter executes the same commands synchronously.

### Arty submission and ownership

1. The CPU stages every referenced object in [graphics SRAM](arty-a7-demo1.md#graphics-sram-layout). TP1 cannot dereference DDR or CPU scratch pointers. A plane GO transfers a descriptor **address**. Setup fetches the descriptor later.
2. The [bridge](../../rtl/soc/cached_graphics.v) accepts SRAM writes and TP1 register stores into one 16-entry asynchronous FIFO. A successful store reply means the bridge queued the write. The graphics side holds a stalled GO until TP1 accepts it. Staging writes stay ahead of the GO that uses them. The bridge FIFO is separate from both queues counted by STATUS.
3. Setup reads and pixel reads or writes share TP1's SRAM port. Pixels win a free port. A stalled setup offer keeps its place. The external [arbiter](../../rtl/memory/sram_arbiter.v) grants the CPU port first, including during LCD capture. Accepted reads return one graphics clock later.
4. A STATUS read follows older writes through the bridge. The [guest fence](../../firmware/examples/doomgeneric/arty_tp1.c) polls until busy clears and checks the sticky error. Fence before recycling storage that TP1 can still read, touching dependent pixels from the CPU, or issuing [LCD PRESENT](arty-a7-lcd.md#data-path). PRESENT orders CPU writes but does not wait for TP1 to finish drawing.

DEMO1 can reuse a plane record without waiting for pixel completion. One producer issues exactly one valid PLANE_GO per record. Before the next write to the same record reaches SRAM, the bridge must deliver 15 intervening plane commands. Setup holds at most eight queued commands and one active command. The original record has therefore left setup, the only reader of its descriptor, bounds and light table. Pixel commands keep separate references to the flat and colormaps. Flat replacement still fences and colormaps stay fixed while drawing.

The [queue depth](../../cmake/designs/TexelPipelineV1Registers.cmake) drives both the RTL and the firmware size assertion. The [plane lifetime regression](../../tests/rtl/arty_graphics/graphics_test.cpp) blocks a submission at full depth and checks the entire framebuffer. Ten and sixteen records must preserve it. Nine must expose premature reuse and incorrect pixels. Changing submission order or skipping a GO requires revisiting this bound.

The CPU and TP1 share the [access decoder](../../rtl/peripherals/texel/texel_pipeline_v1_access.v). Illegal offsets, directions and masks fault before posting. A legal store with malformed command data sets the sticky error when TP1 detects it. Earlier valid pixel commands, including those emitted by a partially processed plane, still drain in order. On shared reset, queued writes and draws can be lost. Reinitialize graphics state before restarting.

### Verification

The [captured TP1 cases](../../tests/rtl/texel_pipeline_v1/pipeline_test.cpp)
use DEMO1 frame 1 command fields from the retired TP0 span study. Its
capture script recorded 40 frames and its independent model checked the
commands. The tests remap addresses to seeded SRAM and crop two spans to
nine pixels. Recover the scripts and procedure with
`git show f57e2ae068a9b7fa4492125baef9e3d85fe6baa1:tools/span_gate/README.md`.

Build `texel-pipeline-v1-sim` and `texel-pipeline-v1-proof` for block-level
verification. `check-doom-index-rd32imd-tp1` runs gameplay and 40-frame receipt parity.
`benchmark-doom-index-rd32imd-tp1` compares 40 rendered frames against native
Doom and reports combined busy, pixel busy, setup busy, fence waits, submit
stalls and SRAM grants. Setup busy includes commands waiting in the setup FIFO.
Pixel busy covers the pixel engine and its queue. A cycle can count toward
both counters. Combined busy counts that cycle once.

The [indexed DEMO1 comparison](../results/texel-pipeline.md) reports clocks,
throughput counters and mapped area for both engines.
