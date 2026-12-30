# Arty A7-100T SoC

The Arty runs interactive E1M1 under NuttX or replays the shareware **DEMO1 recording on E1M5** for benchmarking. One CPU executes the game and schedules drawing. TP1 renders into shared, on-chip graphics SRAM. The display takes a private copy, so the CPU and TP1 can draw the next frame during transmission. Flash boot needs no host. The optional viewer displays frames rendered on the board.

![CPU, DDR controller and TP1 clock domains with two independent command queues and a dual-clock display snapshot](arty-a7-soc.svg)

[Open the diagram](arty-a7-soc.svg) · [CPU pipeline](rd32imd-core.md) · [Boot and DDR](arty-a7-e1m1.md#memory-and-clock-ownership) · [Graphics SRAM](arty-a7-demo1.md#graphics-sram-layout) · [LCD pins and modes](arty-a7-lcd.md)

## Which system is running?

Each bitstream contains its boot ROM. For [standalone boot](../../firmware/nuttx/README.md#standalone-boot-and-recovery), pair it with the matching flash slot. For UART tests, the [host runner](../../tools/arty/bringup.py) loads the guest into DDR. Both streaming images require SW3 on for UART boot. Game guests include the IWAD.

| Boot or host mode | FPGA target | Guest or slot target | Observable result |
|---|---|---|---|
| Power-on | `arty-a7-100t-stream-tft` or `arty-a7-100t-stream` | `arty-stream-slot` | Boot to the shield or Pico, then attach a viewer at any time |
| Power-on | `arty-a7-100t-flash` | `arty-flash-slot` | Standalone Pico game without the Ethernet hardware |
| Power-on | `arty-a7-100t-flash-net` | `arty-flash-net-slot` | [Standalone Ethernet shell](../../firmware/nuttx/README.md#standalone-boot-and-recovery) with SW3 rescue |
| `nuttx-stream-tft` | `arty-a7-100t-stream-tft` | `nuttx-doom-stream` | [Local play and Ethernet on the parallel shield](../../firmware/nuttx/README.md#parallel-tft-shield) |
| `nuttx-stream` | `arty-a7-100t-stream` | `nuttx-doom-stream` | [Local play and Ethernet on the Pico LCD](../../firmware/nuttx/README.md#ethernet-game) |
| `nuttx-lcd` | `arty-a7-100t-console-lcd` | `nuttx-doom-lcd` | Isolate Pico output from Ethernet and flash boot |
| `nuttx` | `arty-a7-100t-console` | `nuttx-nsh` | Isolate NuttShell, UART and timer wakeup from network and display |
| `nuttx-telnet` | `arty-a7-100t-console-net` | `nuttx-telnet` | [Direct Ethernet shell](../../firmware/nuttx/README.md#direct-ethernet-shell) and UART |
| `nuttx-recovery` | `arty-a7-100t-flash` | `nuttx-nsh` | [UART rescue](../../firmware/nuttx/README.md#standalone-boot-and-recovery) with SW3 on |
| `demo1-lcd` | `arty-a7-100t-lcd` | `arty-demo1-game-lcd` | TP1 and physical display |
| `lcd-bars` | `arty-a7-100t-lcd` | `arty-lcd-bars` | Color and orientation check |
| `demo1` | `arty-a7-100t-game` | `arty-demo1-game-tp1` | TP1 with UART readback |
| `demo1-cpu` | `arty-a7-100t-game` | `arty-demo1-game` | Software drawing on the same hardware |
| `e1m1-smoke` | `arty-a7-100t-game` | `arty-game-smoke` | DDR execution and a synthetic frame |
| `e1m1` | `arty-a7-100t-game` | `arty-e1m1-game-tp1` | First frame of E1M1 |
| `e1m1-cpu` | `arty-a7-100t-game` | `arty-e1m1-game` | Software rendering of the same first frame |

### Isolate a board failure

Use a bare board for the [standalone tests](arty-a7.md). Each image runs without loading a game or starting NuttX.

| Host mode | FPGA target | What it isolates |
|---|---|---|
| [`lights`](arty-a7.md#at-the-bench) | `arty-a7-100t-lights` | JTAG, reset and the board clock without a CPU |
| [`cpu`](arty-a7.md#at-the-bench) | `arty-a7-100t` | Base CPU, SRAM and UART echo |
| [`rd32imd`](arty-a7.md#rd32imd-clock-and-cpi) | `arty-a7-100t-rd32imd` | Extended arithmetic, indexed reads and SRAM bank aliasing |
| [`pixels`](arty-a7.md#sram-pixel-benchmark) | `arty-a7-100t-pixels` | CPU byte, word and textured stores to the index buffer |
| [`tp1`](arty-a7.md#tp1-wall-and-floor-jobs) | `arty-a7-100t-tp1` | Wall and floor throughput on a shared SRAM port |
| [`ddr3`](arty-a7-ddr3.md) | `arty-a7-100t-ddr3` | Full-chip memory and refresh checks without caches |

The [standalone TP1 benchmark](arty-a7.md#tp1-wall-and-floor-jobs) uses a single-clock SoC with a 25 MHz CPU and 128 KiB SRAM. The [generic SPI and DMA](spi-dma.md) belong to a separate configuration. The LCD build uses a dedicated [transmitter](../../rtl/peripherals/spi/pico_lcd.v) with the shared [SPI byte shifter](../../rtl/peripherals/spi/spi_byte.v).

## CPU address map

Ranges are inclusive byte addresses. The [physical map](../../cmake/designs/ArtyGameMap.cmake) supplies the bases and masks for the [shared CPU decoder](../../rtl/soc/risc_doom_system.v). [Firmware profiles](../../cmake/designs/ArtyGameSoc.cmake) select which regions each program names and where it links sections. The two indented DDR allocations below sit inside the 256 MiB window.

The [hardware resolver](../../cmake/Soc.cmake) checks port capacity, selected blocks and top parameters. A program can name an entire endpoint or a registered slice of it. The loader calls the DDR image `GAME` and the guest calls that same allocation `ROM0`. The CPU-only program omits TP1 from its linker view while keeping the same FPGA image. Selecting LCD in a headless view fails configuration.

The [decode proof](../../tests/rtl/arty_decode/decode_properties.svh) checks every 32-bit address against independent range comparisons. The [boundary program](../../tests/firmware/arty_map.S) exercises the first and last words, gaps and invalid register operations on both simulated systems. It reads the trap cause, PC and fault address, resumes beyond a younger store and checks that the scratch sentinel survived.

| Start | End | Size | Owner and access |
|---|---|---:|---|
| `0x00000000` | `0x00003fff` | 16 KiB | Boot ROM. Fetch and literal reads share a port. Writes have no effect. |
| `0x10000000` | `0x1000ffff` | 64 KiB | CPU scratch. Loader state, then the DEMO1 stack growing down from `0x10010000`. |
| `0x10040000` | `0x1007ffff` | 256 KiB | Uncached graphics SRAM. Frame at the base, TP1 staging at `0x10050000`. |
| `0x20000000` | `0x2fffffff` | 256 MiB | DDR3L. Separate instruction and data caches share one backing store. |
| ↳ `0x20000000` | `0x207fffff` | 8 MiB | Loader destination, then executable, constants, embedded IWAD and initialization image. |
| ↳ `0x22000000` | `0x227fffff` | 8 MiB | Guest writable data, BSS and heap. The E1M1 guest also places its stack here. |
| `0x30000000` | `0x30ffffff` | 16 MiB | Flash console only. [Serial NOR](spi-dma.md), data reads only. |
| `0x40000000` | `0x40000007` | 8 B | [UART](../../rtl/peripherals/uart/README.md). Low byte of DATA and STATUS. |
| `0x40000040` | `0x4000007f` | 64 B | [TP1](texel-pipeline.md#tp1-wall-and-visplane-setup). Command submission and status. |
| `0x40000080` | `0x4000009f` | 32 B | [Performance counters](arty-a7-e1m1.md). Reading word zero snapshots all eight read-only words. Counting continues. |
| `0x400000a0` | `0x400000af` | 16 B | [LCD](arty-a7-lcd.md#register-contract) or [indexed Ethernet](#indexed-ethernet-video). Configuration, palette, PRESENT and completed transfers. |
| `0x400000c0` | `0x400000df` | 32 B | [Console only](../../firmware/nuttx/README.md#arty-bring-up). [Cycle timer and interrupt levels](memory.md#cycle-timer-and-interrupt-levels). |
| `0x400000f0` | `0x400000f3` | 4 B | Console only. [Input levels](memory.md#input-levels) in bits 0 through 8. Only the [metered TFT](#energy-meter) returns a signature in the upper half. |
| `0x40000100` | `0x4000010f` | 16 B | Network and streaming consoles. [Ethernet](#ethernet) packet queues. |
| `0x40000110` | `0x4000011f` | 16 B | Storage TFT only. [Display shield SD socket](#display-shield-sd-socket). |
| `0x40000140` | `0x4000017f` | 64 B | Metered TFT only. [Energy and sensor snapshots](#energy-meter). |

The `console` and `console-lcd` configurations add two decoder slots and a [64-byte receive queue](../../cmake/designs/CachedTiming.cmake). Interrupt bits 0 through 3 are timer due, RX service, TX service and UART error. The streaming build adds Ethernet RX on bit 4 and grows the UART RX queue to 256 bytes to cover the combined guest’s startup interval. The [UART](../../rtl/peripherals/uart/README.md) raises service interrupts at the configured queue thresholds or on RX timeout. The status register still reports data and space availability. A timer acknowledgment leaves enabled UART interrupts active. The bare-metal game profiles keep eight slots, a one-byte receiver and the CPU interrupt input tied low.

Console software gets the timer frequency and receive depth from `IRQ_TIMER_HZ` and `IRQ_UART_RX_DEPTH` in the generated map. With continuous 8N1 traffic, a FIFO of depth D fills on byte D and overflows on byte D + 1 if nothing drains it. The [load regression](../guides/simulate.md#cached-console) reserves one character of margin. A single display owner must check LCD idle before reading PRESENT. The snapshot still delays interrupts, so include that delay in the receive budget.

Only ROM and DDR supply instructions. Other fetches return an illegal zero word. Unmapped data accesses fault. The LSU checks alignment. Only legal scratch, graphics SRAM and DDR data requests carry the [no-fault guarantee](memory.md#data-reads-and-writes). That guarantee lets the CPU issue younger work and requires the decoder to keep all potentially faulting devices outside these ranges.

## Energy meter

The `arty-a7-100t-power-tft` build extends the streaming TFT configuration. The high half of INPUTS reads `0x504d` after synchronization. The [meter driver](../../firmware/nuttx/boards/common/meter.c) checks that signature before accessing the optional window. Other builds keep the high bits zero and fault on the meter addresses.

The [board reader](../../rtl/boards/arty_xadc.v) runs the [XADC sequencer](https://docs.amd.com/r/en-US/ug480_7Series_XADC/Sequencer-Modes) in simultaneous sampling mode. VAUX1 and VAUX9 measure the 5 V bus together. VAUX2 and VAUX10 measure the external jack voltage and shared core current. The latter uses internal VCCINT from the same scan for its voltage estimate. The jack reading does not enter either product. Each completed scan supplies eight 12-bit codes through the dynamic reconfiguration port.

The [Arty manual, sections 3.1–3.3](https://assets.testequity.com/te1/Documents/pdf/digilent/Digilent_Arty_A7_Reference_Manual.pdf#page=15) gives the divider and current-sense gains. Multiply the normalized input pair by 5.99 V and 4 A and the core pair by 3 V and 2 A. Both codes in each product use a denominator of 4096. The 5 V input includes regulator losses and downstream loads. The core rail feeds logic and block RAM, including the processor and other FPGA logic. Neither channel isolates CPU power. These are nominal conversions with no shunt or amplifier calibration.

The [accumulator](../../rtl/peripherals/power_meter/power_meter.v) integrates the latest pair of raw products every 100 µs. A tick needs a fresh scan with plausible bus and core voltages and unclipped current readings. A gap makes the epoch zero until the next valid tick and advances the epoch for subsequent snapshots. Reads require aligned full words. Writes fault. Reading word zero latches all other words together while accumulation continues. There is one foreground reader.

| Word | Snapshot |
|---|---|
| 0 | Validity epoch |
| 1–2 | 64-bit sum of bus products, low word first |
| 3–4 | 64-bit sum of core products, low word first |
| 5 | Bus voltage and current |
| 6 | External voltage and core current |
| 7 | VCCINT and VCCBRAM |
| 8 | VCCAUX and die temperature |
| 9 | Number of integrated ticks modulo 2³² |

Sensor pairs occupy bits 11–0 and 23–12 in order. The [register manifest](../../cmake/designs/PowerMeter.cmake) generates both interfaces. For the energy in microjoules, scale the bus sum by 2396 / 2²⁴ and the core sum by 600 / 2²⁴. See [Live Stats](../../firmware/nuttx/README.md#uac-live-statistics) for the measurement boundaries.

### Analog pads in openXC7

The [meter probe](../../tests/firmware/arty_console_meter.S) runs under both the metered and ordinary console maps. Only the `--meter-fixture` simulation option supplies synthetic scans. The probe checks accumulation, latching and faulting accesses. The [pad test](../../tests/physical/check_xadc.py) checks the complete digital-to-analog frame delta and the rejection paths against a small package fixture.

The pinned router cannot route the dedicated VAUX paths as ordinary nets. Only the metered build runs the [pad configurator](../../cmake/platforms/arty-a7/xadc_pads.py) between digital frame generation and bitstream assembly. It checks the package pins, tile geometry, simultaneous channel selection and absence of digital users before enabling four input pairs in bank 15. The input-only bit pattern is common to all nine auxiliary pairs in [Digilent’s reference bitstream](https://github.com/Digilent/Arty-A7/releases/tag/100%2FXADC%2F2022.1-2), including AD0 in bank 15. Two switch bits lack names in the pinned database. The normal decoder checks the assembled frames. Recheck this mapping and the [physical readings](../results/arty.md#xadc-energy-per-frame) before porting it to another board or database.

## Ethernet

The [board wrapper](../../rtl/boards/arty_a7_game.v) forwards the 25 MHz reference to the PHY. The [MII MAC](../../rtl/peripherals/ethernet/mii_mac.v) uses the PHY’s separate receive and transmit clocks. This console requires full duplex. The streaming console combines this interface with the indexed framebuffer.

Four RX slots and two TX slots each hold 2 KiB. Asynchronous descriptor FIFOs transfer ownership across clocks. RX publishes a length only after validating size and FCS. A full queue at the start delimiter discards the whole frame. TX pads short packets, appends FCS and holds the slot through the last nibble.

| Offset | Read | Write |
|---|---|---|
| `0x0` | Oldest RX length excluding FCS, zero if empty | Release RX slot |
| `0x4` | Next RX word | Fault |
| `0x8` | One if TX has space | Commit TX length in bytes |
| `0xc` | Fault | Append TX word |

Use full little-endian words. TX takes 14–1,514 bytes and requires exactly the rounded-up word count. Ignore unused bytes of the final RX word. Invalid accesses fault without advancing either queue.

### Indexed Ethernet video

The [graphics bridge](../../rtl/soc/cached_graphics.v) uses the LCD register window at `0x400000a0`. The LCD-only guest reads PRESENT synchronously. After the TP1 fence the streaming guest checks STATUS bit 0 (idle). It writes PRESENT with 1 for the panel alone or 0 for mirrored video. STATUS bit 2 advertises panel-only support. On older images the guest waits for a viewer before posting any frame. The bridge latches the destination on queue admission, when the write completes. The bridge blocks later graphics accesses until [capture](../../rtl/soc/frame_capture.v) finishes and suppresses the second CPU response. Rendering can then resume against the live buffer.

One snapshot holds the 320 × 200 indices and their palette until the selected readers finish. A panel-only frame never starts the packet engine or advances its sequence number. [Ethernet](../../rtl/peripherals/ethernet/indexed_scanout.v) gets priority on each memory request. If either reader is busy, the guest skips the next presentation for both. CONFIG halfword 28 bit 0 turns mirrored requests into Ethernet-only transfers for unpaced DEMO1. It resets to zero and leaves panel-only requests alone.

The board selects one RGB565 mirror at build time. Both use spare memory cycles and keep the same register map, firmware and network protocol.

- The [Pico reader](../../rtl/soc/lcd_scanout.v) clears to black and sends 240 × 180 over SPI.
- The [parallel reader](../../rtl/soc/tft_scanout.v) primes the 480 × 320 shield with color bars. It scales by nearest neighbor to 426 × 320 and leaves 27 black columns on each side. Snapshot and palette reads can stall independently. One buffered color feeds the [8080 writer](../../rtl/peripherals/display/tft_8080.v) high byte first. Each write has three equal phases for setup, WR low and hold. Commands, arguments and the first byte after RAMWR use 33 CPU clocks per phase so D/C can settle. The remaining pixels use two clocks per phase.

After each panel reset the parallel writer loads the [HSD 3.5-inch gamma 2.2 values](https://github.com/prenticedavid/MCUFRIEND_kbv/blob/98da24942ea4b15456ea6f40b4e979ad1dcbc08f/MCUFRIEND_kbv.cpp#L2843-L2845) through [ILI9486 commands E0 and E1](https://www.displayfuture.com/Display/datasheet/controller/ILI9486.pdf#page=180). This changes how the glass renders intermediate shades. Both readers still see the same unmodified palette. Live frames start at the address window and skip the curves.

On the first idle draw after a complete handshake, [firmware](../../firmware/nuttx/boards/common/scanout.h) writes two network-order header templates to CONFIG. Bits 21–16 select a halfword and bits 15–0 supply it. CONFIG writes while busy fault. Hardware reads the local snapshot, sums the UDP payload while writing it to a reserved TX slot, fills the header and commits the length last. No DDR round trip or per-packet CPU interrupt is involved. Two dedicated DMA slots and two software slots alternate at packet boundaries under contention. RX raises a level interrupt that stays masked until the worker drains the queue.

A packet waits at most 4 to 8 ms for a free slot, depending on the CPU clock. The limit rounds 4 ms up to a power of two in clocks. That covers a video packet and a competing CPU packet at 10 Mb/s. A grant on the last clock wins. A timeout drops the rest of the Ethernet picture, consumes its sequence number and leaves the completion count unchanged. The panel finishes independently. A later picture can resume mirroring without a reset.

The [scanout proof](../../tests/rtl/indexed_scanout/indexed_scanout_properties.svh) bounds Ethernet ownership by 51 × (wait limit + 1,314) CPU clocks. At 65 MHz a single wait lasts at most 262,144 clocks (4.03 ms). The conservative whole-picture bound is 13,436,358 clocks (207 ms) if the queue repeatedly stalls. A slow link can still [reduce the panel rate](../results/arty-stream.md#transmit-stalls-in-rtl-simulation).

[Wire format and controls](../../src/doom-stream/README.md) · [Board and simulation results](../results/arty-stream.md)

## From power-on to the first pixel

1. **Configure.** The [board wrapper](../../rtl/boards/arty_a7_game.v) derives the clocks from 100 MHz. After PLL lock and the startup delay, the DDR controller calibrates. The graphics domain leaves reset before the CPU starts at zero. [LD4 through LD7](arty-a7-e1m1.md#run-on-hardware) show calibration, CPU release, DDR execution and halt.
2. **Load.** The [standalone path](../../firmware/nuttx/README.md#standalone-boot-and-recovery) verifies a flash slot or falls back to UART. Over UART the [ROM loader](../../firmware/examples/arty-game-boot/main.c) receives blocks over the 500,000 baud UART, writes DDR, checks a digest by reading through the CPU data path and waits for the host to request execution. It jumps to `0x20000000`. Stores and instruction refills take the same queue. Keep the code immutable after entry because data writes do not invalidate the I-cache.
3. **Draw.** The [game adapter](../../firmware/examples/doomgeneric/arty_tp1.c) stages columns, flats and lighting data on chip. A typical wall job references a local column. TP1 samples the texture, applies a colormap and writes an **8-bit palette index**. The CPU also writes pixels, including status-bar updates. Both preserve pixels the next frame leaves unchanged.
4. **Capture.** [Firmware](../../firmware/examples/doomgeneric/benchmark_platform.c) fences TP1, then reads PRESENT. The [graphics bridge](../../rtl/soc/cached_graphics.v) waits for the previous transmission and orders capture behind older graphics writes. The [snapshot engine](../../rtl/soc/lcd_controller.v) reads 16,000 words through the priority CPU port, about 0.64 ms at 25 MHz. In parallel it copies 256 palette entries. The live frame and staging palette become reusable when PRESENT returns.
5. **Transmit.** The 65 MHz display logic reads the private snapshot. Classic mode samples the whole 320 × 200 source into a centered 240 × 180 window. Palette lookup converts indices to RGB565. SPI sends commands at 8.125 MHz and pixels at up to 32.5 MHz. There is one snapshot, so a faster producer waits at the next PRESENT.

## What counts as complete?

The [CPU](rd32imd-core.md) has two data slots. The SoC adapter can accept a replacement as it registers a response. Two independent queues then carry commands to the slower domains. A reply on one path does not drain the other.

| Event observed by software | Established at that point | Still outstanding or unobserved |
|---|---|---|
| DDR store reply | Store entered the 16 × 64-bit [DDR FIFO](../../rtl/memory/line_cache.v). | Controller acknowledgment can follow later. A cache hit can already see the write. |
| Graphics store or TP1 GO reply | The validated write entered the 16 × 71-bit [graphics FIFO](../../rtl/soc/cached_graphics.v). | SRAM update, job acceptance and pixel writes can follow later. |
| `tp_fence()` returns successfully | An ordered STATUS read found TP1 idle with no sticky error. | The frame has yet to be captured for display. |
| PRESENT read returns | Snapshot and palette are stable for scanout. | Transmission can overlap the next frame. PRESENT alone does not wait for TP1 jobs. |
| LCD-only transfer count advances | The transmitter finished the window and released chip select. | The write-only panel cannot acknowledge visible output. |
| Stream transfer count advances | The last packet containing the palette entered the TX queue. | Network delivery and LCD transfer can finish later. Check idle before presenting again. |

The [DDR path](arty-a7-e1m1.md#ddr-ordering) allows one outstanding 64-byte line refill, split into four 128-bit transfers at 83⅓ MHz. The [physical interface](arty-a7-ddr3.md#reuse-the-controller) runs at 333⅓ MHz on 16 pins, about 666.7 million transfers/s per pin. A cache miss also pays for arbitration, crossing the clock boundary and returning the line.

## Portable memory boundary

Build `arty-boot-logic-estimate` and `arty-lcd-boot-logic-estimate` for the two cached systems at reset PC zero. They stop at the DDR request and reply pins, below the board wrapper. They use the same boot image as the FPGA build. The [generic recipe](../../cmake/platforms/logic-estimate/synth.ys) flattens the logic with Yosys and leaves the following memories as black boxes.

| Storage | Instances | Bits in total | Port contract |
|---|---:|---:|---|
| [Boot ROM](../../rtl/memory/cached_boot_rom.v) | 1 | 131,072 | One enabled 32-bit read. A literal wins over instruction fetch. |
| [Scratch and graphics SRAM](../../rtl/memory/sram.v) | 2 | 2,621,440 | 16,384 and 65,536 words, four byte enables per word. |
| [Branch targets](../../rtl/cores/risc_doom/risc_doom_btb.v) | 1 | 3,520 | 64 × 55, one synchronous read and one write. Separate valid bits clear on reset. |
| [Cache tags](../../rtl/memory/line_cache_tags.v) | 2 | 20,480 | 1,024 × 13 and 512 × 14, including valid. Clear and install take priority over lookup. |
| [Cache data](../../rtl/memory/line_cache_lane.v) | 32 | 786,432 | Sixteen byte lanes per bank. The CPU reads or updates a byte. The controller clock writes fills. |
| TP1 colormaps | 14 | 28,672 | Two pixel banks and twelve setup banks, each 64 × 32. |
| [LCD snapshot](../../rtl/memory/dual_clock_ram.v) | 1 | 524,288 | Graphics writes and the CPU clock reads in separate ownership intervals. |
| [LCD palettes](../../rtl/memory/frame_palette.v) | 1 | 8,192 | Two 256 × 16 arrays. A copy transfers one entry per clock. A lookup returns the previous active color. |

The [estimate regression](../../tests/cmake/check_cached_estimate.py) checks elaborated array shapes, instance paths and final cell types. Headless has 52 macros with 3,591,616 bits. LCD has 54 with 4,124,096 bits. Small queues and the CPU register file are part of the synthesized logic count. The largest array mapped to logic is the 200 × 9 `texel_setup.starts` table. Before synthesis converts arrays into registers, the check rejects arrays above 1,800 bits outside declared macros. [Negative tests](../../tests/cmake/check_cached_mutations.py) exercise this limit and the macro checks using a copy of the LCD estimate.

The estimate excludes the PHY, board clocks and external DDR. An ASIC implementation still needs compatible memory bindings, Liberty timing, LEFs and a physical run.

## Evidence and limits

The [board ledger](../results/arty.md) separates timed playback from verification and records whether anyone saw the panel. Rendering and SPI overlap. A mean below the 28.57 ms budget at 35 FPS cannot establish a deadline for every frame. See the [headless comparison](../results/arty-games.md#cpu-only-comparison) and [LCD measurements](../results/arty-games.md#lcd-playback) for historical results.

The LCD route uses 116 RAMB36 and 20 RAMB18 primitives, equivalent to 126 of 135 full blocks. The nine remaining block equivalents are FPGA capacity. The [2,560 bytes left in graphics SRAM by DEMO1](arty-a7-demo1.md#graphics-sram-layout) are already allocated in hardware. The LCD snapshot has its own RAM and no CPU address.

Use the smallest test that exercises the boundary you changed.

| Question | Check from an initialized [checkout](../../README.md#quick-start) |
|---|---|
| Can a younger store take effect after a redirect or fault? | [Core and fetch simulations and proofs](rd32imd-core.md#how-to-check-the-boundary) |
| Can a queue lose or reorder a word? | `async-fifo-proof` for [shared reset](../../tests/rtl/async_fifo/async_fifo_properties.svh), then `check-arty-game` for integrated data accesses, boot and bridge tests |
| Can TP1 observe recycled memory? | [TP1 regressions](texel-pipeline.md#verification) and the [DEMO1 reference](arty-a7-demo1.md#reproduce-without-hardware) |
| Do addresses, colors and timing survive scanout? | `check-arty-lcd-demo1` decodes SPI at the simulated pins. [Bars and playback](arty-a7-lcd.md#connect-and-check-the-panel) exercise the physical panel. |
| Will the image clock and start? | Build the selected FPGA target, inspect `route.json` and verify [boot on hardware](arty-a7-e1m1.md#run-on-hardware). The SoC simulator models memory and bypasses the physical PLLs and calibration. |

A cold reset discards queued work. Already committed SRAM writes may remain. Re-upload the executable and initialize the framebuffer and palette before reuse. Run `check-arty-ci` to exercise the [reset sequence](arty-a7-e1m1.md#clock-crossings) with interrupted traffic. Standalone FIFO proofs assume shared reset assertion and cannot establish the behavior of the entire board during loss of calibration.

## Compare placements

Change `SEED` in the image’s `doom_cpu_add_xc7_bitstream` call in
[CMakeLists.txt](../../CMakeLists.txt). Keep the netlist and constraints
fixed. Rebuild that image and compare the final clock lines in
`build/targets/<image>/route.log` with [the recorded sweep](../results/arty.md#routed-game-images-on-2026-12-25).

## Display shield SD socket

The optional `console-storage-tft` profile keeps the metered display, Ethernet and boot flash. Its [mode 0 port](../../rtl/peripherals/spi/sd_spi.v) drives the [Hosyond shield](https://manuals.plus/asin/B0B5ML6R5L) with the [Arty header](https://github.com/Digilent/digilent-xdc/blob/master/Arty-A7-100-Master.xdc) at 3.3 V. IO10 selects the card. IO11 carries MOSI, IO12 is MISO with a pull-up, and IO13 carries SCK. No pins are shared with the boot flash. The Pico LCD uses the same header as this socket and must remain disconnected.

| Offset | Low byte | Reset |
|---|---|---|
| 0 | Write starts eight clocks, MSB first. Read returns the last byte. | No transfer |
| 8 | Bit 0 asserts active-low select. Software controls it across bytes. | Deselected |
| 12 | Half-period in CPU cycles minus one, clamped to a minimum of 1. | 255 |

Only accesses with byte lane zero enabled affect the device. Offset 4 reads zero. The peripheral stalls new requests until the final falling edge, independently of MISO. A CPU can safely issue a read after a data store without polling. A disconnected card cannot hold the bus. The software driver is responsible for card timeouts and sending the initial clocks with select high. See [timing](../results/arty.md#display-shield-storage).

The storage simulator accepts `--sd image` before `--meter-fixture`. Writes change an in-memory copy of the affected sectors for the lifetime of one process. Use `--sd-fault low` for a stuck data line, `slow:2048` for delayed responses, `read:2115` or `write:2115` for a corrupt read of a sector written in this run or a corrupt write at that sector, or a number such as `15` to remove the card after that many sector writes. A fresh initialization sequence reconnects a removed card with its earlier writes intact. The decode proof covers storage alongside the existing device combinations.
