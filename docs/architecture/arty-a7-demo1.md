# DEMO1 on the Arty A7-100T

The Doom v1.9 shareware IWAD records DEMO1 on **E1M5**. Its 13-byte header is followed by 5,026 four-byte player commands and a single end marker. DoomGeneric runs one game tic per frame and stops after the final command, before the engine reports timedemo completion through its error path. The final 320 × 200 index buffer stays in on-chip graphics SRAM for inspection. These benchmarks run without video, sound or input. Use the [Pico-LCD-1.3 build](arty-a7-lcd.md) for video playback.

Both headless guests use the [E1M1 bitstream, loader and memory map](arty-a7-e1m1.md). RD32IMD runs at 65 MHz and TP1 at 25 MHz. The software baseline runs the same demo with no TP1 submissions. Both use the on-board USB cable and the same DDR3L and SRAM paths. See the [current system](arty-a7-soc.md) for the display variant and the [hardware results](#tp1-hardware-results) for the measured headless revisions.

## Run on the board

Follow the [Arty setup](arty-a7.md), initialize the LLVM and DoomGeneric submodules, configure with `cmake --preset default` and close other programs using UART B. Each command loads a volatile FPGA configuration and replaces the contents of the guest's DDR3L and graphics memory. Flash is untouched. Add `--serial SERIAL` to select one board.

```sh
python3 tools/arty/bringup.py demo1 --frames 40
python3 tools/arty/bringup.py demo1
python3 tools/arty/bringup.py demo1-cpu
python3 tools/arty/bringup.py demo1-cpu --timed
python3 tools/arty/bringup.py demo1 --timed
```

At 500,000 baud the loader needs about two minutes to upload and verify each image. Leave the board powered until the host reports a verified final frame.

* **Verification** checks a 32-bit digest for each completed frame. The guest waits for acknowledgement before reusing SRAM. The host also reads and compares all 64,000 indices at frames 1, 40 and the end. A digest mismatch triggers an immediate readback to `mismatch-N.idx`. The host leaves that frame in place and fails the run.
* **Timing** runs without per-frame hashing or host acknowledgements. The host measures elapsed monotonic time between the first and last complete three-byte frame markers. The full run covers 5,025 intervals. It includes the guest's marker writes and USB timing uncertainty. It excludes upload, game initialization, the first render and final readback. The host verifies every marker and the final 64,000 indices. Use verification mode for intermediate pixel checks.

Successful runs save `receipt.json` and `frame.idx` under `build/targets/arty-demo1-game-tp1/hardware/{verify,timed}/`. Software runs use `arty-demo1-game`. The short runs append `-40` to the mode directory. Repeating a run replaces the receipt at that path. The receipt includes the guest hash. Record the bitstream hash separately when comparing hardware revisions.

### UART playback protocol

After the [loader](arty-a7-e1m1.md) transfers control, the [guest](../../firmware/examples/doomgeneric/benchmark_platform.c) sends `DEMO1\n`. The [host](../../tools/arty/demo1.py) sends ASCII `V` for verification or `T` for timing, followed by a little-endian 16-bit frame count. Only the LCD guest accepts an optional [configuration byte](arty-a7-lcd.md#display-controls) before the letter. The CLI supports 40 or 5,026 frames.

The guest sends ASCII `F` and a little-endian 16-bit frame number starting at 1. In verification mode it appends the little-endian 32-bit digest and holds the frame until the host sends `.`. While waiting, `r` requests the raw buffer. In timing mode the next frame can start immediately. After the last frame the guest [serves](../../firmware/examples/arty-e1m1-boot/readback.h) `DONE\n`, answers `r` with the final buffer and repeats the marker on `?`. A guest benchmark failure reports `FAIL\n` and waits for a restart.

## Texture reuse

Both renderers keep Doom's draw order. A wall segment often uses one texture for many columns, but successive columns can sample different parts of that texture. The guests reuse the source data across segments and frames.

* **TP1** uses [graphics SRAM](../../firmware/examples/doomgeneric/e1m1_tp1.c) for 512 opaque wall columns of 128 bytes each and eight 4 KiB floor or ceiling textures. The CPU resolves each column on first use and gives TP1 its local address before submitting the job. A four-way table uses the translated texture number and wrapped column. Flats use the translated lump number. This keeps animated textures distinct and avoids stale pointers when Doom reclaims a lump. A hit leaves the queue running. Before overwriting a populated slot, the CPU waits for queued work to finish. Replacement is first in, first out within each set or the flat pool.
* **CPU only** builds a [column pointer table](../../firmware/examples/doomgeneric/patches/demo1-cpu-columns.patch) on first use of each wall texture. Composite columns stay allocated for the demo. Read-only patches, sprites and flats come directly from the [embedded IWAD](../../firmware/examples/doomgeneric/demo1_cpu.h). This works because the guest uses one immutable, aligned WAD. The CPU's data cache serves repeated reads without copying texels through the graphics bridge.

The Arty guest uses TP1's **direct column** mode even on a hit. The CPU looks up the column and passes its SRAM address. The [wall patch](../../firmware/examples/doomgeneric/patches/demo1-short-walls.patch) leaves the hardware directory field zero. The [plane patch](../../firmware/examples/doomgeneric/patches/demo1-planes.patch) resolves flats before publishing each descriptor.

### Graphics SRAM layout

The headless TP1 and LCD guests share this layout. The [staging code](../../firmware/examples/doomgeneric/e1m1_tp1.c) reserves the first 64 KiB and places `struct graphics` immediately after it. Offsets below are relative to `0x10040000`. They describe the current 32-bit firmware layout. Only the framebuffer location and dimensions are fixed by the [snapshot reader](../../rtl/soc/arty_lcd.v).

| Start | Bytes | Contents and lifetime |
|---|---:|---|
| `0x00000` | 65,536 | 64,000 live indices in row order and 1,536 unused bytes. Preserve unchanged pixels across frames. |
| `0x10000` | 8,704 | 34 aligned colormaps. Each translates a texture index into a framebuffer index. |
| `0x12200` | 40,960 | Fine sine table copied at initialization. |
| `0x1c200` | 3,360 | Slopes, distance scales and view angles copied on the first plane. The demo keeps the view geometry fixed. |
| `0x1cf20` | 65,536 | 128 sets of four opaque wall columns. Fence before replacing a populated way. |
| `0x2cf20` | 6,144 | 32 wall lighting tables. Fence on wrap. |
| `0x2e720` | 42,496 | Eight plane slots. Each holds a 64-byte descriptor, 640 bytes of vertical bounds, a 4,096-byte flat and 512 bytes of lighting pointers. Descriptor and flat reuse have independent cursors. |
| `0x38d20` | 16,384 | Ring of 128 short wall and sprite columns. Populate only the sampled indices and fence on wrap. |
| `0x3cd20` | 224 | Tail padding for 256-byte alignment. |
| `0x3ce00` | 12,800 | Unallocated by these guests. |

The CPU and TP1 both write the live framebuffer. [Renderer fences](../../firmware/examples/doomgeneric/patches/texel-pipeline.patch) preserve painter order for CPU effects and the status bar. The [TP1 ownership rules](texel-pipeline.md#arty-submission-and-ownership) also apply before display capture. The LCD snapshot lives in separate block RAM. Its RGB565 palette converts the final indices to colors after TP1 lighting.

### Staging traffic

The functional interpreter measured the following averages for frames 2–5,026, comparing the original firmware at `7d5e6e5` with the resident version on the same recording. These are CPU uploads into graphics SRAM. They exclude framebuffer stores and do not measure DDR3L bus traffic.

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

## Stack placement

After verifying the uploaded image, the bootloader jumps to the guest and never returns. The [DEMO1 profiles](../../cmake/designs/ArtyE1M1Map.cmake) give the guest the full 64 KiB CPU scratch SRAM at `0x10000000`. Startup sets the stack pointer to `0x10010000` before the first call. Reset starts the bootloader again. Neither program assumes the scratch contents survived intact.

The [linker](../../firmware/runtime/rom.ld) uses `STACK_REGION` for the descending stack and `DATA_REGION` for initialized data, BSS and the heap. The latter defaults to the stack region on profiles that share memory. Both DEMO1 guests retain their 8 MiB data window at `0x22000000` and regain the old 64 KiB stack reservation for the heap. The executable and WAD remain at `0x20000000`. The E1M1 single-frame guests keep their DDR3L stack.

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

An instruction cache hit takes four CPU clocks from request to delivery. Fetch can reuse a credit on the following clock. The original two credits thus limited sequential throughput even on hits. The Arty DDR profile uses five, the smallest window that can sustain one request per clock with this return path. Other core profiles still default to two.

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

These measurements predate the LCD integration. The [current headless target](../../CMakeLists.txt) uses placement seed 3. The 44.77 FPS figure belongs to the earlier seed 1 image identified below.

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

On the first DDR build, seed 4 had a 17.039 ns path from the writeback instruction class through arithmetic request acceptance to a multiply/divide result register enable. Writeback now decides cancellation without waiting for trap address selection. The divider prepares its saturation limit locally. Only an accepted operation can publish a result. The commit proof checks the new cancellation signal against the original architectural condition. Directed tests cover interrupt entry, return, reset and consecutive saturating divides.

The table compares routed estimates in MHz with identical constraints and placement options. CPU slack at seed 1 grew from 0.181 ns to 0.854 ns against the 15.384 ns constraint. The chosen seed stayed at 1. The number of placements meeting every requirement rose from one to two. Seed 4 moved to a longer load/store control path, so the improvement depends on placement.

| Seed | CPU before | CPU after | DDR before | DDR after | Graphics before | Graphics after |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 65.78 | 68.82 | 93.40 | 88.18 | 42.42 | 40.27 |
| 2 | 59.25 | 61.28 | 99.71 | 80.08 | 39.80 | 38.51 |
| 3 | 60.06 | 66.37 | 90.33 | 93.94 | 37.57 | 40.65 |
| 4 | 58.69 | 47.04 | 91.13 | 85.27 | 39.01 | 36.93 |

The TP1 simulator measured 51,233,424 clocks and 14,092,075 retired instructions in both versions over frames 2–40, or 3.635620 CPI. The benchmark samples both counts at the stop bit of the final byte of each frame marker. All 40 frame digests matched the native reference in a separate simulation.

### Posted graphics writes and branch comparison

The CPU now queues graphics SRAM and TP1 writes together. The [graphics bridge](arty-a7-e1m1.md) checks access legality before accepting a write. A STATUS read waits behind all older writes. With posting alone, none of the first three placements met 65 MHz. Comparing branch operands directly in EX removed the ALU selection logic from the decision path. The board used seed 1. Frequencies below are routed estimates in MHz.

| Seed | CPU with posting alone | CPU with direct comparison | DDR with direct comparison | Graphics with direct comparison |
|---:|---:|---:|---:|---:|
| 1 | 61.51 | 70.08 | 86.48 | 46.23 |
| 2 | 63.08 | 66.10 | 94.98 | 41.77 |
| 3 | 64.77 | 66.64 | 103.81 | 41.75 |

The comparator preserved all 40 simulated frame digests and the 45,660,615 clocks for frames 2–40 with posting. The UART benchmark measured 14,169,707 retired instructions and 3.222411 CPI. The board result combines both changes. The instruction and data caches remain 64 KiB and 32 KiB.

### Early scratch and DDR loads

The [data adapter](arty-a7-e1m1.md#cpu-data-accesses) starts RAM reads on request acceptance and can accept a new request while registering the previous reply. The integrated boot test measured adjacent scratch loads retiring one clock apart and warm DDR loads two clocks apart. The same test checks ordering through a masked store, a busy data cache, reset and access faults.

With the same cache sizes, simulated TP1 frames 2–40 took 39,427,143 clocks and 14,178,844 retired instructions, or 2.780702 CPI. This saved 13.65% of the clocks over the previous build. All 40 simulated frame digests matched. On the board the full demo saved 3.50 ms per frame. All three placements passed the clock and crossing checks. The board used seed 1.

| Seed | CPU MHz | DDR MHz | Graphics MHz |
|---:|---:|---:|---:|
| 1 | 70.59 | 91.89 | 40.47 |
| 2 | 65.14 | 91.24 | 46.61 |
| 3 | 68.16 | 102.27 | 38.56 |

### CPU-only comparison

The same early-load bitstream (`f9fe60fee00c`) ran the scratch-stack software guest (`3a538ebdcd5d`) with TP1 idle. All 5,026 native digests and all bytes at frames 1, 40 and 5,026 matched. The separate timed run took 172.041 s over 5,025 intervals, or 34.24 ms per frame and **29.21 FPS**. With TP1, the board delivered **44.77 FPS**, a 53.3% throughput gain that saved 11.90 ms per frame. These averages include rendering and game logic. They do not measure how often an individual frame exceeds the 28.57 ms budget.

## Reproduce without hardware

```sh
cmake --build --preset default --target check-arty-demo1
```

The target builds the native reference and both guest images. The two `doom.arty_demo1` tests run the full recording in the functional interpreter and compare every digest and all three raw checkpoints. The TP1 test also checks for register writes on every frame. Both tests stop before the last acknowledgement, which would read the board-only performance counters. Run `check-arty-demo1-firmware` to repeat just these comparisons. They also run in `check-project`.

The [guest regression](../../tests/software/arty_demo1.cpp) fills scratch SRAM with a known pattern, checks the stack pointer and bottom guard at the greeting and each frame, then reports the deepest changed word. The [linker regression](../../tests/firmware/check_stack.cmake) checks shared and separate memory bounds, including a stack reservation that exceeds the dedicated region.

Run `ctest --preset default -V -R '^doom[.]arty_demo1[.]tp1$'` to see the mean CPU staging stores and bytes for frames 2–5,026. The test counts store widths above the first 64 KiB of graphics SRAM. Its 40 KiB per frame limit allows changes to transient staging while catching a return to copying every wall column or every flat.

The focused Verilator run preloads DDR and checks three successive TP1 frames over the simulated UART, including DDR traffic, new TP1 writes for each frame and the final completion marker. The underlying E1M1 target checks the boot handshake, cache and board integration. The host tests cover short and full playback, missing markers, corrupt data and failure before acknowledgement.

## How the reference is defined

The native renderer, software guest and TP1 guest all require E1M5, active demo playback and one new tic per frame. The digest starts at 2166136261. For each little-endian word of four indices, XOR it into the accumulator, then multiply by 16777619 modulo 2³². [CheckDemo1.cmake](../../firmware/examples/doomgeneric/CheckDemo1.cmake) pins the SHA-256 of the complete digest stream and each raw checkpoint. Per-frame digests can collide. The three raw comparisons are byte-exact.

Three issues appeared beyond the existing 40-frame regression.

| First affected frame | Problem | DEMO1 change |
|---:|---|---|
| 140 | TP1 padded a short wall column with zeroes where Doom sampled bytes past the nominal height. | Stage the samples used by the projected wall. |
| 714 | A slightly negative sprite start wrapped to sample 127 in a short post. | Clamp the first sample to zero before drawing. |
| 2,046 | The last column of a composite door sampled the byte just past its allocation. | Initialize 127 extra bytes after the composite to cover the maximum overhang of a 128-byte column. |

The last two changes define previously out-of-bounds reads in both the native and guest renderers. The TP1 staging change is specific to the accelerated guest. The build applies these patches in its output directory. The pinned upstream checkout, E1M1 and the historical 40-frame benchmark keep their original sources. The first 40 frames still have the same concatenated SHA-256, `fd16448267e51b630a1d029b3f44727269c460609c7d28f87dfab62fc1deb8f9`.
