# Arty game benchmark history

The [E1M1 test](../architecture/arty-a7-e1m1.md) times startup through the first frame and compares every index on each cold boot. [DEMO1 playback](../architecture/arty-a7-demo1.md) measures sustained throughput after the first frame and checks intermediate output in a separate verification run. The [board results ledger](arty.md) identifies the surviving receipts and records which LCD runs stayed visible.

[First frame](#e1m1-first-frame) · [Texture and stack traffic](#demo1-memory-traffic) · [Firmware timing](#measured-playback) · [Hardware timing](#tp1-hardware-results) · [LCD playback](#lcd-playback) · [Frame times](#full-demo1-frame-times)

## E1M1 first frame

The results below describe the original two-slot E1M1 build (`afbf249`). It used 100 RAMB36E1 and 18 RAMB18E1 primitives, equivalent to 109 of 135 full blocks. CPU, DDR controller and graphics clocks ran at 65, 83⅓ and 25 MHz. With seed 4, the original routed estimates were 71.02, 93.88 and 42.83 MHz respectively. A second placement at seed 6 also met all three targets. The estimates do not qualify operation at the higher rates. The [subsequent hardware runs](#tp1-hardware-results) used DEMO1.

### Is instruction capacity the bottleneck?

The two Verilator profiles ran the same TP1 guest at the same three clock rates with a 32 KiB write-through data cache and an ordered DDR latency model. In both runs, TP1 issued 23,142 SRAM writes and the guest produced the pinned frame.

| I-cache | Instruction line refills | Data line refills | Clocks through first frame |
|---|---:|---:|---:|
| 8 KiB | 50,260 | 59,079 | 84,402,046 |
| 64 KiB | 2,695 | 59,079 | 83,471,192 |

More instruction capacity cut refills by 94.6% and saved 1.1% of total clocks. That comparison isolates capacity and conflict misses. It says little about the cost of a hit, a redirect or a later gameplay frame.

The larger improvement came from reducing the number of transfers. With 64 KiB of instruction cache, the original byte-oriented copy and fill loops produced 3,039,728 DDR writes and took 144,303,201 clocks. [Aligned word copies and fills](../../firmware/examples/doomgeneric/arty_memory.c) reduced that to 1,382,846 writes and 83,471,192 clocks, a 42.2% reduction in elapsed cycles. The [E1M1 checks](../architecture/arty-a7-e1m1.md#reproduce-without-a-board) cover alignment, tail bytes and guard regions.

### Arty readback

Three pairs of cold boots on one Arty A7-100T alternated `e1m1-cpu` and `e1m1`. Each command reloaded the same bitstream, recalibrated DDR, transferred the selected guest and compared its returned frame. All six measurements below matched the native SHA-256 `d52e4c6b5a93bef31d1439678d8d529c3970f97e26b559cb31bde6e3d325511f`.

| Renderer | Run 1 clocks | Run 2 clocks | Run 3 clocks | Median at 65 MHz | I refills per run |
|---|---:|---:|---:|---:|---:|
| RD32IMD software | 78,703,491 | 78,780,699 | 78,710,640 | 1.210933 s | 3,713 |
| RD32IMD and TP1 | 78,852,000 | 78,849,043 | 78,771,473 | 1.213062 s | 2,695 |

The TP1 median was 2.13 ms longer (0.18%). The first frame included startup, level loading and CPU transfers of texture and lighting data into graphics SRAM. The [DEMO1 measurements](#measured-playback) cover sustained playback. The simulated preload and physical boot left different data cache contents at entry, and the memory model used a fixed response latency.

## DEMO1 memory traffic

### Staging traffic

The functional interpreter measured the following averages for frames 2–5,026, comparing the original firmware at `7d5e6e5` with the resident version on the same recording. These counts cover CPU uploads into graphics SRAM. They exclude framebuffer stores and do not measure DDR3L bus traffic.

| TP1 staging per frame | Original | With reuse |
|---|---:|---:|
| Full wall column copies | 478.445 | 1.606 |
| Flat copies | 9.889 | 0.584 |
| Store requests | 57,770 | 16,894 |
| Bytes written | 124,677 | 25,529 |

### Where the CPU samples textures

A separate CPU-only Verilator experiment placed the first two distinct 4 KiB flats in either CPU scratch SRAM or graphics SRAM. The two test images differed only in their SRAM addresses. Both passed all 40 RTL frame checks. The table covers frames 2–40 with TP1 idle, after filling the two slots. The clock rates were 65 MHz for the CPU and 25 MHz for graphics.

| CPU source | Total CPU cycles | DDR read bursts | Cycle change |
|---|---:|---:|---:|
| IWAD via data cache | 167,760,183 | 757,056 | Baseline |
| CPU scratch SRAM | 166,449,153 | 715,676 | −0.78% |
| Graphics SRAM | 181,486,514 | 715,676 | +8.18% |

Both SRAM placements reduced DDR reads. The graphics bridge took about 16 CPU cycles per sample compared with two in private SRAM. TP1 reads graphics SRAM locally. The small CPU gain from reserving 8 KiB of scratch was specific to this opening scene, so the full CPU guest keeps the direct IWAD path.

### Stack placement

The functional interpreter counted the following mean CPU accesses per frame over frames 2–5,026. Counts are taken before the data cache and exclude instruction fetch. All displaced accesses went to scratch SRAM. Retired instruction counts were unchanged.

| Renderer | DDR loads with DDR stack | DDR loads with SRAM stack | DDR stores with DDR stack | DDR stores with SRAM stack |
|---|---:|---:|---:|---:|
| CPU only | 245,189 | 205,758 | 59,085 | 24,652 |
| CPU with TP1 | 122,853 | 87,596 | 43,627 | 18,930 |

In a trace from startup through the end of DEMO1, the lowest stack pointer was `0x1000F610` in both guests, 2,544 bytes below the top. The deepest changed word was 2,540 bytes below the top. Other workloads can have deeper calls.

## Measured playback

The same Arty A7-100T and FPGA bitstream ran the original firmware at `7d5e6e5`, texture reuse at `699bcd9` and texture reuse with the scratch stack. Each renderer uses the pinned DoomGeneric revision `e257a095` and Doom v1.9 shareware IWAD. Both scratch-stack guests matched all 5,026 native frame digests in verification mode and all 64,000 indices at frames 1, 40 and 5,026. Each timing below is one cold boot with a separate final-frame comparison. Gains compare each step with the preceding version of the same renderer.

| Renderer | Firmware | 5,025 intervals | Mean frame time | Frames/s | Throughput gain |
|---|---|---:|---:|---:|---:|
| RD32IMD software | Original | 396.048 s | 78.82 ms | 12.69 | — |
| RD32IMD software | Direct IWAD and column tables | 379.304 s | 75.48 ms | 13.25 | 4.4% |
| RD32IMD software | Also use scratch stack | 339.107 s | 67.48 ms | 14.82 | 11.9% |
| RD32IMD with TP1 | Original | 330.243 s | 65.72 ms | 15.22 | — |
| RD32IMD with TP1 | Resident columns and flats | 221.076 s | 44.00 ms | 22.73 | 49.4% |
| RD32IMD with TP1 | Also use scratch stack | 191.864 s | 38.18 ms | 26.19 | 15.2% |

Moving the stack saved 8.00 ms per frame in software and 5.81 ms with TP1. With both changes, TP1 delivered 1.77× the throughput of the software guest. The recording needs one rendered frame per tic to play at its original speed in this test. At 35 frames/s the budget is 28.57 ms. This baseline exceeded the budget by 9.61 ms per frame on average. The [subsequent hardware changes](#tp1-hardware-results) brought the average down to 22.34 ms. These results cover one recording and include the cost of staging data for TP1.

The verified and timed software guest SHA-256 prefixes were `0377c6e608ca` with the DDR stack and `3a538ebdcd5d` with the scratch stack. TP1 used `41b4dbf8612f` and `3efa1d4a696b`, respectively. Only the initial stack pointer and heap limit changed in the two guest binaries. All four ran on bitstream `86f9b9453221`. The digest stream matched the pinned native reference `45559a1c5a3e`.

## Increasing the fetch window

An instruction cache hit takes four CPU clocks from request to delivery. Fetch can reuse a credit on the following clock. The original two credits thus limited sequential throughput even on hits. The Arty DDR profile used five, the smallest window that can sustain one request per clock with this return path. The core default was two.

The table shows mean CPU clocks per frame in Verilator using the scratch-stack TP1 guest. Each depth matched the native digests for the first 40 frames in a separate check. Depth 2 reproduced the original per-frame clocks. Depth 4 recovered 89.8% of the clock savings at depth 5.

| Fetch credits | Frames 2–12 | Frames 2–40 | Clocks saved over frames 2–40 |
|---:|---:|---:|---:|
| 2 | 1,847,038 | 1,708,356 | — |
| 3 | 1,727,658 | 1,592,891 | 6.76% |
| 4 | 1,685,439 | 1,552,754 | 9.11% |
| 5 | 1,667,002 | 1,535,076 | 10.14% |

To repeat a row, use the fetch-only revision `38a78bc`, select `fetch_depth` on `rd32imd-arty-ddr` in [RiscDoomCore.cmake](../../cmake/designs/RiscDoomCore.cmake) and run `cmake --build --preset default --target benchmark-arty-demo1-tp1`. The simulator preloads DDR, checks TP1 activity and measures the intervals between UART markers in timed mode. This short prefix is faster than the full demo and the DDR model uses a fixed reply latency. Use the full board playback to judge the 35 FPS target.

## TP1 hardware results

The board ran the same scratch-stack TP1 guest (`3efa1d4a696b`) at 65 MHz CPU, 83⅓ MHz DDR controller and 25 MHz graphics throughout. Each row includes a separate verification pass with all 5,026 native digests and exact index buffers at frames 1, 40 and 5,026. Timed runs cover 5,025 intervals and compare the final buffer. Each result is one run.

These measurements predate the LCD integration. The 44.77 FPS figure belongs to the seed 1 image identified below. The [board ledger](arty.md) distinguishes it from the later seed 3 headless target.

| Cumulative hardware change | Time | ms/frame | FPS | Gain over prior row |
|---|---:|---:|---:|---:|
| Two fetch credits | 191.864 s | 38.18 | 26.19 | — |
| Five fetch credits | 172.025 s | 34.23 | 29.21 | 11.5% |
| Posted DDR stores | 153.450 s | 30.54 | 32.75 | 12.1% |
| Shorter CPU control paths | 153.546 s | 30.56 | 32.73 | −0.06% |
| Posted graphics writes and direct branch comparison | 129.851 s | 25.84 | 38.70 | 18.25% |
| Early loads and data slot reuse | 112.242 s | 22.34 | 44.77 | 15.69% |

Routed frequency estimates in MHz indicate timing margin at the configured clocks. The build also checks the delays between clock domains. Resource counts are placed LUTs and equivalent 36 Kib blocks out of 135.

| Design | CPU | DDR | Graphics | LUTs | Blocks | Bitstream SHA-256 prefix |
|---|---:|---:|---:|---:|---:|---|
| Two fetch credits | 71.02 | 93.88 | 42.83 | 14,863 | 109 | `86f9b9453221` |
| Five fetch credits | 68.80 | 95.41 | 38.57 | 14,745 | 109 | `28e827a79ba8` |
| Posted DDR stores | 65.78 | 93.40 | 42.42 | 14,970 | 109 | `e6ced7cc652b` |
| Shorter CPU control paths | 68.82 | 88.18 | 40.27 | 14,591 | 109 | `94e06327b5bd` |
| Posted graphics writes and direct branch comparison | 70.08 | 86.48 | 46.23 | 14,954 | 109 | `162fef65ccc2` |
| Early loads and data slot reuse | 70.59 | 91.89 | 40.47 | 14,839 | 109 | `f9fe60fee00c` |

The first two builds used placement seed 4. Only seed 1 of the four tested placements met the clock requirements with posted DDR stores. That change added 225 LUTs and preserved the 16 data-cache byte lanes as dual-port block RAM. Over DEMO1 frames 2–40 in simulation, the CPU spent an average of 3.00 clocks waiting per DDR store, down from 19.37. The total number of stores remained 540,893.

### CPU timing margin

On the first DDR build, seed 4 had a 17.039 ns path from the writeback instruction class through arithmetic request acceptance to a multiply/divide result register enable. The revised writeback logic decided cancellation without waiting for trap address selection. The divider prepares its saturation limit locally. Only an accepted operation can publish a result. The commit proof checks the new cancellation signal against the original architectural condition. Directed tests cover interrupt entry, return, reset and consecutive saturating divides.

The table compares routed estimates in MHz with identical constraints and placement options. CPU slack at seed 1 grew from 0.181 ns to 0.854 ns against the 15.384 ns constraint. The chosen seed stayed at 1. The number of placements meeting every requirement rose from one to two. Seed 4 moved to a longer load/store control path, so the improvement depends on placement.

| Seed | CPU before | CPU after | DDR before | DDR after | Graphics before | Graphics after |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 65.78 | 68.82 | 93.40 | 88.18 | 42.42 | 40.27 |
| 2 | 59.25 | 61.28 | 99.71 | 80.08 | 39.80 | 38.51 |
| 3 | 60.06 | 66.37 | 90.33 | 93.94 | 37.57 | 40.65 |
| 4 | 58.69 | 47.04 | 91.13 | 85.27 | 39.01 | 36.93 |

The TP1 simulator measured 51,233,424 clocks and 14,092,075 retired instructions in both versions over frames 2–40, or 3.635620 CPI. The benchmark samples both counts at the stop bit of the final byte of each frame marker. All 40 frame digests matched the native reference in a separate simulation.

### Posted graphics writes and branch comparison

This build queued graphics SRAM and TP1 writes together. The [graphics bridge](../architecture/arty-a7-e1m1.md#graphics-ordering) checks access legality before accepting a write. A STATUS read waits behind all older writes. With posting alone, none of the first three placements met 65 MHz. Comparing branch operands directly in EX removed the ALU selection logic from the decision path. The board used seed 1. Frequencies below are routed estimates in MHz.

| Seed | CPU with posting alone | CPU with direct comparison | DDR with direct comparison | Graphics with direct comparison |
|---:|---:|---:|---:|---:|
| 1 | 61.51 | 70.08 | 86.48 | 46.23 |
| 2 | 63.08 | 66.10 | 94.98 | 41.77 |
| 3 | 64.77 | 66.64 | 103.81 | 41.75 |

The comparator preserved all 40 simulated frame digests and the 45,660,615 clocks for frames 2–40 with posting. The UART benchmark measured 14,169,707 retired instructions and 3.222411 CPI. The board result combines both changes. The instruction and data caches stayed at 64 KiB and 32 KiB.

### Early scratch and DDR loads

The [data adapter](../architecture/arty-a7-e1m1.md#cpu-data-accesses) starts RAM reads on request acceptance and can accept a new request while registering the previous reply. The integrated boot test measured adjacent scratch loads retiring one clock apart and warm DDR loads two clocks apart. The same test checks ordering through a masked store, a busy data cache, reset and access faults.

With the same cache sizes, simulated TP1 frames 2–40 took 39,427,143 clocks and 14,178,844 retired instructions, or 2.780702 CPI. This saved 13.65% of the clocks over the previous build. All 40 simulated frame digests matched. On the board the full demo saved 3.50 ms per frame. All three placements passed the clock and crossing checks. The board used seed 1.

| Seed | CPU MHz | DDR MHz | Graphics MHz |
|---:|---:|---:|---:|
| 1 | 70.59 | 91.89 | 40.47 |
| 2 | 65.14 | 91.24 | 46.61 |
| 3 | 68.16 | 102.27 | 38.56 |

### CPU-only comparison

These board timings are historical. The current CPU-only guest (`266b61bed4b4`) shares the revised DEMO1 copy and fill routines and the [status bar patch](arty-demo1-software.md#unchanged-status-bar-numbers). It passed the full functional replay. Its board frame rate remains unmeasured.

The same early-load bitstream (`f9fe60fee00c`) ran the scratch-stack software guest (`3a538ebdcd5d`) with TP1 idle. All 5,026 native digests and all bytes at frames 1, 40 and 5,026 matched. The separate timed run took 172.041 s over 5,025 intervals, or 34.24 ms per frame and **29.21 FPS**. With TP1, the board delivered **44.77 FPS**, a 53.3% throughput gain that saved 11.90 ms per frame. These averages include rendering and game logic. They do not measure how often an individual frame exceeds the 28.57 ms budget.

## LCD playback

The [LCD build](../architecture/arty-a7-lcd.md) tested on the board used seed 1. All three placements of netlist `f047d7f55968` passed the clock and crossing checks. These are routed frequency estimates in MHz. The CPU, DDR controller and graphics clocks ran at 65, 83.33 and 25 MHz.

| Seed | CPU | DDR controller | Graphics |
|---:|---:|---:|---:|
| 1 | 69.54 | 94.65 | 38.82 |
| 2 | 71.81 | 84.16 | 38.76 |
| 3 | 66.09 | 85.69 | 38.61 |

Seed 1 used 15,383 LUTs, 8 DSPs, 116 RAMB36 and 20 RAMB18. That left nine of 135 equivalent 36 Kib blocks. The snapshot and palette added 17 equivalents over the [headless build](#early-scratch-and-ddr-loads).

On the first prototype, clocking both commands and pixels at 32.5 MHz produced a black screen with the backlight still on while UART frame markers continued. The same board and wiring displayed the entire demo at 16.25 MHz. All 5,026 digests and all 64,000 bytes at frames 1, 40 and 5,026 matched the reference on that run. This is why the driver now separates command and pixel rates.

With 8.125 MHz commands and 32.5 MHz pixels, the full 240 × 180 demo stayed visible through the last frame. The timed run used bitstream `c0bb8a2e9e85` and guest `2c0ab7596dba`. All 64,000 final indices matched the native reference. The headless row uses the [previous TP1 measurement](#cpu-only-comparison) on the same board.

| TP1 output | 5,025 intervals | Mean frame time | Frames/s |
|---|---:|---:|---:|
| Headless | 112.242 s | 22.34 ms | 44.77 |
| LCD, classic, fast | 130.363 s | 25.94 ms | 38.55 |

Displaying each frame added 3.61 ms on average. The mean was below the 28.57 ms budget for 35 frames/s. The timing run does not measure individual frame deadlines or the panel's internal refresh rate.

## Full DEMO1 frame times

At `eb619e8`, **1,090 of 5,025 simulated LCD intervals exceeded the 35 FPS budget**. The headless system also missed 970 of those deadlines. Frame 4,054 was the slowest in both runs. Its headless interval was 0.661 ms shorter than the LCD interval.

| Verilator observation | FPS | Mean ms | p95 ms | p99 ms | Worst ms | Over 28.57 ms | Longest consecutive stretch over budget |
|---|---:|---:|---:|---:|---:|---:|---|
| Headless UART frame markers | 44.67 | 22.385 | 34.477 | 40.076 | 45.445 | 970 (19.3%) | 146 frames, 4,131–4,276 |
| LCD SPI transfers completed | 38.50 | 25.972 | 35.151 | 40.720 | 46.106 | 1,090 (21.7%) | 189 frames, 4,088–4,276 |

The [physical board](arty.md#tp1-at-114a1ec) averaged 44.77 and 38.54 FPS on the same TP1 binaries. Its receipts give whole-run timing only. The simulation used the [ordered DDR model](../../sim/arty_game/main.cpp) with 11 memory-clock edges of latency, 65 MHz CPU, 83⅓ MHz memory and 25 MHz graphics. The LCD used the 240 × 180 window and 32.5 MHz pixel transfers.

### Measurement boundaries

Host probes extended the timed run from 40 to 5,026 frames. They checked the index buffer against all native digests at the guest's frame markers without pausing execution. Intervals start after frame 1. Percentiles use nearest rank. An interval exceeds the budget when its CPU clock count times 35 exceeds 65,000,000.

| UART markers 1–5,026 | Guest SHA-256 prefix | CPU clocks | Retired | CPI |
|---|---|---:|---:|---:|
| Headless | `3efa1d4a696b` | 7,311,446,688 | 2,749,797,522 | 2.659 |
| LCD | `2c0ab7596dba` | 8,483,133,758 | 2,750,905,245 | 3.084 |

The [guest](../../firmware/examples/doomgeneric/benchmark_platform.c) waits for SPI completion at the first and last markers. Interior markers follow the snapshot. The final UART gap therefore includes the last transfer and reaches 53.224 ms. The [LCD completion counter](../../rtl/soc/lcd_controller.v) measured 30.616 ms between the last two transfers. The LCD completion intervals totaled 8,483,133,759 clocks, one more than the LCD UART intervals. The panel has no refresh feedback.

### Unmodified TP1 simulation baseline

The [tracked benchmarks](../architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation) use the RTL and guest images from `d6938c1`. Both simulations matched all 5,026 native digests and every archived UART clock and retirement sample. Both 256-frame opening sections reproduced the first 256 rows of their full run byte for byte. At the LCD pins, chip select rose two CPU clocks before each archived completion sample. All 5,025 SPI intervals matched.

| Simulation | UART clocks | Retired | CPI | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Over budget |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Headless, 2–256 | 300,541,813 | 110,419,540 | 2.721817 | 18.132 | 29.333 | 31.624 | 32.554 (236) | 14 / 255 |
| Headless, 2–5,026 | 7,311,446,688 | 2,749,797,522 | 2.658904 | 22.385 | 34.477 | 40.076 | 45.445 (4,054) | 970 / 5,025 |
| Headless, 4,001–4,100 | 212,308,119 | 83,716,616 | 2.536033 | 32.663 | 44.558 | 45.244 | 45.445 (4,054) | 66 / 100 |
| LCD, 2–256 | 395,644,639 | 110,456,422 | 3.581907 | 23.959 | 30.067 | 33.170 | 39.712 (2) | 16 / 255 |
| LCD, 2–5,026 | 8,483,133,758 | 2,750,905,245 | 3.083761 | 25.972 | 35.151 | 40.720 | 46.106 (4,054) | 1,090 / 5,025 |
| LCD, 4,001–4,100 | 221,117,644 | 83,732,973 | 2.640748 | 34.018 | 45.199 | 45.881 | 46.106 (4,054) | 67 / 100 |

Clocks and CPI use the CPU samples at the UART markers. LCD frame times use SPI completions. The original headless 40-frame request still takes 39,427,143 clocks and retires 14,178,844 instructions between markers 1 and 40. The same span in the full replay takes the same clocks and retires 122 more instructions. The guest continues rendering while the UART finishes sending marker 40.

### Where time went

* **Display.** PRESENT waited for acceptance in 2,753 intervals. All were within budget. On frame 4,054 it waited zero clocks. Copying the snapshot took 41,600 CPU clocks (0.640 ms) every frame.
* **CPU.** Headless averaged 223,331 clocks per frame with a DDR load at the head of the retirement queue awaiting a reply, including cache hits. The D cache refilled on 3.57% of reads. Decode could advance but lacked an instruction for 212,847 clocks per frame, including redirect recovery. The iterative multiplier occupied MEM without an older queued result for 64,448 clocks per frame. These observations overlap and cannot be added to predict savings.
* **Plane setup.** In a separate functional replay of the headless guest, [firmware](../../firmware/examples/doomgeneric/arty_tp1.c) copied both 320-byte edge arrays for 49,691 planes. Of 31,802,240 byte stores, 13,048,424 fell inside the inclusive column ranges [TP1 scans](../../rtl/peripherals/texel/texel_setup.v). On frame 4,054 those counts were 15,360 and 4,468.
* **Sprite and short-wall setup.** Frame 4,029 had the most retired instructions headless. Of 55,326 sample stores on that frame, 48,000 repeated the previous destination in the same call to `arty_sprite_column`. Across the full replay, 6,968,578 of 38,159,819 sample stores repeated. The interpreter establishes the work performed. Frame times come from Verilator.

### Sprite and short-wall sampling

[Copying each visited byte once](../../firmware/examples/doomgeneric/arty_samples.h) for steps up to one texel reduced simulated frame time by **1.38% headless and 0.77% on LCD** relative to the [unmodified replay](#unmodified-tp1-simulation-baseline). Both runs matched all 5,026 native digests. The change was more valuable in frames 4,001–4,100, where mean time fell 9.45% headless and 6.71% on LCD. The number of late frames in that scene stayed the same. Frame 4,054 remained the slowest and took 0.024 ms longer headless and 0.030 ms longer on LCD.

| Verilator at 65 MHz | UART clocks | Retired | CPI | FPS | Mean ms | p95 ms | p99 ms | Worst ms | Over budget |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Headless, 2–5,026 | 7,210,845,145 | 2,654,443,951 | 2.716518 | 45.30 | 22.077 | 33.782 | 38.016 | 45.469 | 895 / 5,025 |
| Headless, 4,001–4,100 | 192,253,951 | 71,803,535 | 2.677500 | 33.81 | 29.578 | 39.005 | 40.189 | 45.469 | 66 / 100 |
| LCD, 2–5,026 | 8,417,538,710 | 2,655,542,502 | 3.169800 | 38.80 | 25.771 | 34.484 | 38.658 | 46.136 | 1,011 / 5,025 |
| LCD, 4,001–4,100 | 206,286,484 | 71,819,579 | 2.872288 | 31.51 | 31.736 | 39.674 | 40.865 | 46.136 | 67 / 100 |

LCD frame times use SPI completions, totaling 8,417,538,712 clocks for the full replay and 206,286,483 for the late scene. CPU clocks and retirements use UART markers in both builds. Headless retired 3.47% fewer instructions, enough to offset higher CPI. The separate 40-frame headless request took 39,486,436 clocks and retired 14,154,922 instructions. That opening was 0.15% slower and had only 347 repeated sample bytes.

In a functional interpreter replay of frames 2–5,026, the 1,164,707 calls with steps up to one texel read and wrote each required byte exactly once. The other 694,476 calls kept the per-pixel loop. Removing 6,968,578 repeated bytes and using aligned word copies where possible cut sample stores from 38,159,819 to 26,226,607. Frame 4,029 alone went from 55,326 stores to 6,993. Its headless simulation time fell from 45.244 to 34.365 ms.

The shared staging routine changed the TP1 guest SHA-256 prefixes to `6fcc4f649b56` (DEMO1 headless), `8ca1f6e5f9b7` (LCD) and `233d8db4be7d` (E1M1). The native digest stream stayed at `45559a1c5a3e`. RTL, clock settings and the CPU-only guest were unchanged.

### Aligned plane edges

[Copying only the words covering each plane](../architecture/arty-a7-demo1.md#texture-reuse) reduced mean simulated frame time by **3.90% headless and 2.08% on LCD** relative to [sprite sampling](#sprite-and-short-wall-sampling). Both simulations matched all 5,026 native digests and the first 256 rows of each replay matched the short run exactly. The change brought 199 headless and 201 LCD intervals within the 35 Hz budget. No previously on-time interval missed it. Every headless interval improved. On LCD, 2,848 intervals improved, 1,526 were unchanged and 651 took one extra 65 MHz clock each.

| Verilator at 65 MHz | UART clocks | Retired | CPI | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Over budget |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Headless, 2–5,026 | 6,929,952,629 | 2,491,722,126 | 2.781190 | 47.13 | 21.217 | 32.197 | 36.233 | 42.934 (4,054) | 696 / 5,025 |
| Headless, 4,001–4,100 | 179,911,204 | 65,751,849 | 2.736215 | 36.13 | 27.679 | 36.451 | 37.316 | 42.934 (4,054) | 57 / 100 |
| LCD, 2–5,026 | 8,242,825,140 | 2,492,826,911 | 3.306618 | 39.63 | 25.236 | 32.909 | 36.925 | 43.585 (4,054) | 810 / 5,025 |
| LCD, 4,001–4,100 | 194,192,948 | 65,767,870 | 2.952702 | 33.47 | 29.876 | 37.118 | 37.985 | 43.585 (4,054) | 59 / 100 |

LCD frame times use SPI completions, totaling 8,242,825,141 clocks overall and 194,192,947 in the late scene. CPU clocks, retired instructions and CPI use UART markers. Headless retired 6.13% fewer instructions while CPI rose 2.38%. The separate headless 40-frame request took 38,350,517 clocks and retired 13,333,124 instructions.

In frames 4,001–4,100, mean time fell 6.42% headless and 5.86% on LCD. **Frame 4,054 remained the worst** even after saving 2.535 ms headless and 2.551 ms on LCD. Its 24 planes required 1,156 aligned word stores in place of 15,360 byte stores.

A functional interpreter trace of the headless guest counted 49,691 plane submissions over frames 2–5,026. Edge stores fell from 31,802,240 to 3,345,167 (89.48% fewer). Those word stores transferred 13,380,668 bytes for 13,048,424 active bytes. The difference includes alignment padding and one word copied twice on each of 11,684 full-width planes. The trace found no change to plane order, ranges or slots.

The new edge layout and submission code changed the guest SHA-256 prefixes to `5be3c6612a6b` (DEMO1 headless), `4580dd4efc71` (LCD) and `8eb87a40d8a2` (E1M1 TP1). The native digests remained at `45559a1c5a3e`. RTL, clocks and the CPU-only guest stayed unchanged.

### Branch target buffer

The [predictor comparison](arty-branch-prediction.md) covers both table sizes, the training policies and all 42 placement attempts. With 64 entries the 65 MHz simulations reached **51.92 FPS headless and 41.11 FPS on LCD**. The headless run missed the 35 Hz deadline 295 times, down from 696. The LCD run missed it 363 times, down from 810.

### Pipelined multiplier

The [multiplier comparison](arty-multiplier.md) covers the pipelined multiplier alone and with the 64-entry predictor. Together they reached **54.80 FPS headless and 41.72 FPS with LCD output in simulation**. The best combined headless route reached only 60.20 MHz. Both board images keep the 64-entry predictor and iterative multiplier.
