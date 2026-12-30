# DEMO1 on the Arty A7-100T

The Doom v1.9 shareware IWAD records DEMO1 on **E1M5**. Its 13-byte header is followed by 5,026 four-byte player commands and a single end marker. DoomGeneric runs one game tic per frame and stops after the final command, before the engine reports timedemo completion through its error path. The final 320 × 200 index buffer stays in on-chip graphics SRAM for inspection. These benchmarks run without video, sound or input. Use the [Pico-LCD-1.3 build](arty-a7-lcd.md) for video playback.

Both headless guests use the [game bitstream, loader and memory map](arty-a7-e1m1.md). RD32IMD runs at 65 MHz and TP1 at 25 MHz. The software baseline runs the same demo with no TP1 submissions. Both use the on-board USB cable and the same DDR3L and SRAM paths. See the [current system](arty-a7-soc.md) for the display variant and the [board ledger](../results/arty.md#demo1-on-2026-12-23) for paired verification and timing results.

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

If the upload stops, let the loader exit and rerun the same command. It reloads the FPGA and uploads the whole guest again before verifying DDR. The boot ROM may still be waiting for the rest of a packet, so it could read a new UART command as payload. Check the [attempt journal](../results/arty.md#read-a-new-run) before trusting an older `latest` receipt.

* **Verification** checks a 32-bit digest for each completed frame. The guest waits for acknowledgement before reusing SRAM. The host also reads and compares all 64,000 indices at frames 1, 40 and the end. A digest mismatch triggers an immediate readback to `mismatch-N.idx`. The host leaves that frame in place and fails the run.
* **Timing** runs without per-frame hashing or host acknowledgements. The host measures elapsed monotonic time between the first and last complete three-byte frame markers. The full run covers 5,025 intervals. It includes the guest's marker writes and USB timing uncertainty. It excludes upload, game initialization, the first render and final readback. The host verifies every marker and the final 64,000 indices. Use verification mode for intermediate pixel checks.

For timed headless TP1, the host rejects a counter duration that differs from the host interval by more than 20 ms plus 1% of host time. This tolerates USB scheduling jitter. Agreement on the total cannot rule out errors in individual intervals.

To archive a successful board run, use the fixed directory printed by the loader, without the trailing `result.json`.

```sh
python3 tools/arty/archive.py build/targets/arty-demo1-game-tp1/hardware/timed/runs/"$RUN_ID"
```

Only the printed `public.json` is for sharing. Its sibling `private/` holds the original receipt, readbacks and `SHA256SUMS`. Keep journals and failed runs private too. The command rejects unknown fields, changed or missing readbacks and repeat exports. Copy the archive off the build disk before cleanup.

TP1 results live under `build/targets/arty-demo1-game-tp1/hardware/{verify,timed}/`. Software runs use `arty-demo1-game`. Short runs append `-40` to the mode directory. Each attempt has a [run directory](../results/arty.md#read-a-new-run). The `receipt.json` and `frame.idx` links follow the latest successful check. Compare the bitstream and guest hashes before pairing a timed result with a verification pass.

### UART playback protocol

For [standalone LCD playback](arty-a7-lcd.md#restart-with-btn0), send the optional display byte followed by `P` after the guest greeting. This command has no frame count. The guest replies `PLAY\n` at each start, sends the usual three-byte frame markers and emits `DONE\n` only for a complete recording. It needs no further UART input. A BTN0 restart begins a new sequence at frame 1.

After the [loader](arty-a7-e1m1.md) transfers control, the [guest](../../firmware/examples/doomgeneric/benchmark_platform.c) sends `DEMO1\n`. The [host](../../tools/arty/demo1.py) sends ASCII `V` for verification or `T` for timing, followed by a little-endian 16-bit frame count. Only the LCD guest accepts an optional [configuration byte](arty-a7-lcd.md#display-controls) before the letter. The CLI supports 40 or 5,026 frames.

The guest sends ASCII `F` and a little-endian 16-bit frame number starting at 1. In verification mode it appends the little-endian 32-bit digest and holds the frame until the host sends `.`. While waiting, `r` requests the raw buffer. In timing mode the next frame can start immediately. After the last frame the guest [serves](../../firmware/examples/arty-game-boot/readback.h) `DONE\n`, answers `r` with the final buffer and repeats the marker on `?`. A guest benchmark failure reports `FAIL\n` and waits for a restart.

In timed headless TP1 playback, the guest also reads the [clock counter](arty-a7-e1m1.md) between the two frame-number bytes. It saves one 32-bit sample per frame in a 20,104-byte DDR array while the UART shifts the marker. The measured interval includes this instrumentation. The LCD and CPU-only guests do not collect samples.

After `DONE`, the host requests the log twice with `t`. Each reply contains `CLK`, a little-endian 16-bit frame count and that many little-endian 32-bit samples. The host requires identical replies, saves the sample payload in `frame_clocks.bin` and records its SHA-256 and statistics under `frame_clocks` in the receipt. Top-level FPS still measures the host interval. The FPGA distribution uses successive differences modulo 2³² and a 65 MHz clock. The first sample starts the interval for frame 2. Percentiles use nearest ranks, and a frame is late when its clocks multiplied by 35 exceed 65,000,000. See the [measurement cost](../results/arty-frame-counters.md).

## Texture reuse

Both renderers keep Doom's draw order. A wall segment often uses one texture for many columns, but successive columns can sample different parts of that texture. The guests reuse the source data across segments and frames.

* **TP1** uses [graphics SRAM](../../firmware/examples/doomgeneric/arty_tp1.c) for 512 opaque wall columns of 128 bytes each and eight 4 KiB floor or ceiling textures. The CPU resolves each column on first use and gives TP1 its local address before submitting the job. A four-way table uses the translated texture number and wrapped column. Flats use the translated lump number. This keeps animated textures distinct and avoids stale pointers when Doom reclaims a lump. A hit leaves the queue running. Before overwriting a populated slot, the CPU waits for queued work to finish. Replacement is first in, first out within each set or the flat pool.
* **CPU only** builds a [column pointer table](../../firmware/examples/doomgeneric/patches/demo1-cpu-columns.patch) on first use of each wall texture. Composite columns stay allocated for the demo. Read-only patches, sprites and flats come directly from the [embedded IWAD](../../firmware/examples/doomgeneric/demo1_cpu.h). This works because the guest uses one immutable, aligned WAD. The CPU's data cache serves repeated reads without copying texels through the graphics bridge.

The Arty guest uses TP1's **direct column** mode even on a hit. The CPU looks up the column and passes its SRAM address. The [wall patch](../../firmware/examples/doomgeneric/patches/demo1-short-walls.patch) leaves the hardware directory field zero. The [plane patch](../../firmware/examples/doomgeneric/patches/demo1-planes.patch) resolves flats before publishing each descriptor.

For sprites and short walls, [sample staging](../../firmware/examples/doomgeneric/arty_samples.h) copies only the indices the renderer visits. A step of at most one texel per pixel visits a contiguous range, often repeating the same texel many times. The CPU counts whole texel crossings through the last pixel, splits the copy at index 128 if needed and copies each byte once. A complete turn needs just one 128-byte copy. Larger steps can skip bytes, so those draws keep the original per-pixel loop. Bytes outside the sampled range can still hold data from the previous use of the slot.

For each floor or ceiling plane, the CPU [copies the words](../../firmware/examples/doomgeneric/arty_edges.h) covering columns `minx` through `maxx` on each edge. The slot mirrors the four guard bytes in Doom's `visplane_t`. This places the top and bottom arrays at byte offsets 1 and 323 within the aligned edge storage, matching their alignment in DDR. The two copies can share one boundary word. Both read it from the same address. [TP1 setup](../../rtl/peripherals/texel/texel_setup.v) uses absolute column numbers and ignores stale columns outside the submitted range.

### CPU work around TP1

The DEMO1 [copy and fill routines](../../firmware/examples/doomgeneric/arty_memory.c) handle leading bytes until the destination is word aligned. Copies can do this when both pointers have the same offset within a word. They then transfer four words at a time, followed by single words and the remaining bytes. Different offsets use byte copies. Each 132-byte sample slot lets the CPU shift a 128-byte column by zero to three bytes to match its source. This keeps the reads inside the sampled range even for a short sprite post.

The TP1 [wall loop](../../firmware/examples/doomgeneric/patches/demo1-short-walls.patch) keeps the current column, scale and projected bounds local to a segment and writes the final state back on exit. For short walls it copies from a resident lump immediately, before another allocation can reclaim it. Missing lumps and composite columns still use `R_GetColumn`.

The CPU draws [fuzz columns](../../firmware/examples/doomgeneric/arty_fuzz.h) in place. After clipping the borders and waiting for TP1, it reads the first upper neighbor. Each new output becomes the upper neighbor for the next pixel. Lower neighbors still come from the live framebuffer. Every load of `COLORMAP` refreshes the CPU copy of row six, including reloads at the same address.

The DEMO1 guests draw a status bar number only when it changes or the bar needs a [full refresh](../results/arty-demo1-software.md#unchanged-status-bar-numbers). Live NuttX play also redraws numbers when the previous frame showed help, since the help page covers the bar. The native reference still redraws every number on every frame.

### Graphics SRAM layout

The headless TP1 and LCD guests share this layout. The [staging code](../../firmware/examples/doomgeneric/arty_tp1.c) reserves the first 64 KiB and places `struct graphics` immediately after it. Offsets below are relative to `0x10040000`. They describe the current 32-bit firmware layout. Only the framebuffer location and dimensions are fixed by the [snapshot reader](../../rtl/soc/lcd_controller.v).

| Start | Bytes | Contents and lifetime |
|---|---:|---|
| `0x00000` | 65,536 | 64,000 live indices in row order and 1,536 unused bytes. Preserve unchanged pixels across frames. |
| `0x10000` | 8,704 | 34 aligned colormaps. Each translates a texture index into a framebuffer index. |
| `0x12200` | 40,960 | Fine sine table copied at initialization. |
| `0x1c200` | 3,360 | Slopes, distance scales and view angles copied on the first plane. The demo keeps the view geometry fixed. |
| `0x1cf20` | 65,536 | 128 sets of four opaque wall columns. Fence before replacing a populated way. |
| `0x2cf20` | 6,144 | 32 wall lighting tables. Fence on wrap. |
| `0x2e720` | 19,520 | 16 plane records. Each holds a 64-byte descriptor, 644 bytes of padded vertical bounds and 512 bytes of lighting pointers. Setup consumes all three. |
| `0x33360` | 32,768 | Eight 4 KiB flats. Pixels can still read the flat after setup finishes. Fence before replacement. |
| `0x3b360` | 16,896 | 128 short wall and sprite slots of 132 bytes each. Populate only the sampled indices and fence on wrap. |
| `0x3f560` | 160 | Tail padding for 256-byte alignment. |
| `0x3f600` | 2,560 | Unallocated by these guests. |

The CPU and TP1 both write the live framebuffer. [Renderer fences](../../firmware/examples/doomgeneric/patches/texel-pipeline.patch) preserve painter order for CPU effects and the status bar. The [TP1 ownership rules](texel-pipeline.md#arty-submission-and-ownership) also apply before display capture. The LCD snapshot lives in separate block RAM. Its RGB565 palette converts the final indices to colors after TP1 lighting.

The [staging and texture measurements](../results/arty-games.md#demo1-memory-traffic) compare SRAM uploads and CPU reads from each memory path.

## Stack placement

After verifying the uploaded image, the bootloader jumps to the guest and never returns. The [DEMO1 profiles](../../cmake/designs/ArtyGameSoc.cmake) give the guest the full 64 KiB CPU scratch SRAM at `0x10000000`. Startup sets the stack pointer to `0x10010000` before the first call. Reset starts the bootloader again. Neither program assumes the scratch contents survived intact.

The [linker](../../firmware/runtime/rom.ld) uses `STACK_REGION` for the descending stack and `DATA_REGION` for initialized data, BSS and the heap. The latter defaults to the stack region on profiles that share memory. Both DEMO1 guests retain their 8 MiB data window at `0x22000000` and regain the old 64 KiB stack reservation for the heap. The executable and WAD remain at `0x20000000`. The E1M1 single-frame guests keep their DDR3L stack.

See the [stack traffic measurements](../results/arty-games.md#stack-placement) and [playback timings](../results/arty-games.md#measured-playback) for the cost of those accesses.

## Reproduce without hardware

```sh
cmake --build --preset default --target check-arty-demo1
```

The target builds the native reference and all three guest images. `doom.arty_demo1.guests` checks the [SHA-256 pins](../../tests/firmware/check_arty_guests.cmake) for the unpadded CPU, TP1 and LCD binaries. The `cpu` and `tp1` tests run the full recording in the functional interpreter and compare every digest and all three raw checkpoints. The TP1 test also checks for register writes on every frame. Both tests stop before the last acknowledgement, which would read the board-only performance counters. Run `check-arty-demo1-firmware` to repeat just these comparisons. They also run in `check-project`.

The [guest regression](../../tests/software/arty_demo1.cpp) fills scratch SRAM with a known pattern, checks the stack pointer and bottom guard at the greeting and each frame, then reports the deepest changed word. The [linker regression](../../tests/firmware/check_stack.cmake) checks shared and separate memory bounds, including a stack reservation that exceeds the dedicated region.

Run `ctest --preset default -V -R '^doom[.]arty_demo1[.]tp1$'` to see the mean CPU staging stores and bytes for frames 2–5,026. The test counts store widths above the first 64 KiB of graphics SRAM. Its 40 KiB per frame limit allows changes to transient staging while catching a return to copying every wall column or every flat.

The focused Verilator run preloads DDR and checks three successive TP1 frames over the simulated UART, including DDR traffic, new TP1 writes for each frame and the final completion marker. The underlying E1M1 target checks the boot handshake, cache and board integration. The host tests cover short and full playback, missing markers, corrupt data and failure before acknowledgement.

The native engine also captures every palette request from the WAD. Both the guest and reference use raw PLAYPAL colors. Stock DoomGeneric applies a gamma table even at level zero, so its colors can differ slightly. Each DEMO1 frame stores 256 little-endian RGB565 entries in `palettes.bin`. The LCD simulator checks the active table at each fenced marker, including after replay. Index digests alone miss the damage tint on frames 61–66. The first-frame SPI comparison checks the scaler and wire order separately.

### Time TP1 frames in simulation

See the [TP1 software results](../results/arty-demo1-software.md) for the latest headless and LCD simulations. The earlier [frame-time comparison](../results/arty-frame-time.md) tracks the original and selected guests, FPGA placements and board measurements.

Use the [Doom inputs](../guides/simulate.md#doom) and the default preset. Each target runs the cached Arty SoC in Verilator. The baseline full replays took about 48 minutes headless and 60 minutes with LCD on the development Mac. Host speed affects the wait, while the reported frame times use simulated clocks.

```sh
cmake --build --preset default --target benchmark-arty-demo1-tp1-short
cmake --build --preset default --target benchmark-arty-demo1-tp1-full
cmake --build --preset default --target benchmark-arty-lcd-demo1-short
cmake --build --preset default --target benchmark-arty-lcd-demo1-full
```

Each run writes `frames.csv` and `receipt.json` together under its target directory. The receipt records the model configuration reported by the simulator, input and output hashes, source revisions, clock and retirement totals and late frame numbers. The short checks pin clocks, retirement and cadence over frames 2–256. A full benchmark records new costs for comparison. Failed and interrupted replays keep the receipt and completed rows in `failed-*`. A digest mismatch also saves the failing row, with an empty SPI time if scanout was still running. The last passing run stays current.

Both lengths send the same timed request for 5,026 frames. The short run covers the opening section and stops the simulator after frame 256, including its SPI transfer on LCD. **Use the full run to judge an optimization.** It checks all 5,026 frames and the final `DONE` message and reports frames 4,001–4,100 separately. Replaying the preceding frames preserves the game, cache and device state going into that scene.

The [simulator](../../sim/arty_game/main.cpp) checks each 320 × 200 index buffer against the [native reference](#how-the-reference-is-defined) without issuing a bus request or waiting for an acknowledgement. TP1 has finished drawing when the guest sends `F`. At the midpoint of its stop bit, the [UART](../../rtl/peripherals/uart/uart.v) can have at most one more byte queued. The guest still has to send the high frame-number byte before it can start the next frame.

Each successful run writes `build/targets/<target>/frames.csv` with one row per frame. The [report](../../sim/arty_game/frame_times.py) subtracts successive cumulative samples, so frame 1 establishes the starting point. The 5,025 intervals in a full run include frames 2–5,026.

* CPU clocks and retired instructions come from the third marker byte's stop bit. CPI is total clocks divided by total retirements. After a completed headless run the simulator also retrieves the guest samples and checks each interval against the independently timed markers. The 256-frame prefix ends before readback.
* Headless frame times use the same UART markers. LCD times use successive chip-select releases after complete SPI transfers. This separates the final display drain from the CPU timing.
* The report uses nearest-rank p95 and p99. An interval exceeds the 28.57 ms budget when its clocks multiplied by 35 exceed the CPU frequency in Hz.

The original `benchmark-arty-demo1-tp1` and `benchmark-arty-lcd-demo1` still request exactly 40 frames. A 40-frame guest finishes on frame 40, so its last interval can differ from frame 40 in a longer replay. Compare like runs against the [simulation baseline](../results/arty-games.md#full-demo1-frame-times).

### Profile TP1 in simulation

Use the same inputs as the [timed runs](#time-tp1-frames-in-simulation). Replace `-full` with `-short` to inspect the opening 256 frames. Both profiles keep the 65 MHz CPU, 25 MHz graphics clock and native digest checks.

```sh
cmake --build --preset default --target profile-arty-demo1-tp1-full
cmake --build --preset default --target profile-arty-lcd-demo1-full
```

The [observer](../../sim/arty_game/tp1_profile.h) samples signals immediately before each relevant rising edge. It writes cumulative counters to `build/targets/<target>/metrics.csv` beside `frames.csv`. The [report](../../sim/arty_game/tp1_profile.py) pairs rows by frame number, CPU clocks and retired instructions. It checks clock ratios, SRAM grants, completed commands and pixel counts between every pair of UART markers.

* **TP1 activity** counts graphics edges with queued or active setup or pixel work. Simultaneous work counts once toward busy time. A command waiting in the upstream bridge has yet to enter TP1.
* **SRAM traffic** counts one grant per transfer. Enabled byte lanes give the number of pixels written. The report separates setup reads blocked by pixel work from TP1 requests displaced by CPU or LCD traffic.
* **CPU waits** include graphics FIFO backpressure and polling from the first accepted STATUS read returning busy through the first idle reply. An idle probe alone contributes nothing. The FIFO count excludes polling intervals. LCD results separate delays before PRESENT acceptance from time pending during the snapshot.

For headless runs the report also counts intervals that would still exceed the 35 Hz budget after subtracting the measured waits. This calculation holds all other work fixed. It includes polling instructions and protocol overhead in the amount subtracted, so the result is optimistic. LCD frame cadence uses SPI completions, while all activity counters use UART markers.

## How the reference is defined

The native renderer, software guest and TP1 guest all require E1M5, active demo playback and one new tic per frame. The digest starts at 2166136261. For each little-endian word of four indices, XOR it into the accumulator, then multiply by 16777619 modulo 2³². [CheckDemo1.cmake](../../firmware/examples/doomgeneric/CheckDemo1.cmake) pins the SHA-256 of the complete digest stream and each raw checkpoint. Per-frame digests can collide. The three raw comparisons are byte-exact.

Three issues appeared beyond the existing 40-frame regression.

| First affected frame | Problem | DEMO1 change |
|---:|---|---|
| 140 | TP1 padded a short wall column with zeroes where Doom sampled bytes past the nominal height. | Stage the samples used by the projected wall. |
| 714 | A slightly negative sprite start wrapped to sample 127 in a short post. | Clamp the first sample to zero before drawing. |
| 2,046 | The last column of a composite door sampled the byte just past its allocation. | Initialize 127 extra bytes after the composite to cover the maximum overhang of a 128-byte column. |

The last two changes define previously out-of-bounds reads in both the native and guest renderers. The TP1 staging change is specific to the accelerated guest. The build applies these patches in its output directory. The pinned upstream checkout, E1M1 and the historical 40-frame benchmark keep their original sources. The first 40 frames still have the same concatenated SHA-256, `fd16448267e51b630a1d029b3f44727269c460609c7d28f87dfab62fc1deb8f9`.
