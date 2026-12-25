# doom-cpu

<img src="assets/logos/risc-heavy-v2.png" alt="RISC-DOOM" width="480">

RISC-DOOM is a custom 32-bit CPU designed to run Doom. Its [five-stage Verilog core](rtl/cores/risc_doom/risc_doom_core.v) supports optional multiply, divide and fixed-point instructions. A [hardware texel pipeline](docs/architecture/texel-pipeline.md) can take over texture drawing. The [benchmarks](#measure-each-pipeline-optimization) show how many cycles it takes to render the same frames with different hardware.

The [Arty A7-100T SoC](docs/architecture/arty-a7-soc.md) played the shareware DEMO1 recording on a Pico-LCD-1.3 at [**38.55 FPS**](docs/results/arty.md) with a 65 MHz CPU and a 25 MHz TP1. The [architecture guide](docs/architecture/README.md) maps the implementation, tests and measured results.

The [instruction set](docs/isa/risc-doom.md) is a design draft. The functional interpreter checks firmware behavior. Verilator measures cycles with modeled memory. The [routed chip layouts](#explore-the-hardware) use evaluation libraries and would need further work for fabrication.

## Quick start

Install Git, CMake 3.28 or newer, Ninja, Clang and Clang++ with C++20 support, GNU Make, Bison and Python 3. On macOS, install the Xcode Command Line Tools for Clang and the macOS SDK.

Clone the repository and run two host tests. These need only the main checkout and the tools above.

```sh
git clone https://github.com/tonysamaritano/doom-cpu.git
cd doom-cpu
cmake --preset default
cmake --build --preset default --target rd32-interpreter-test doom-poc-test
ctest --preset default -R '^(interpreter[.]isa[.]rd32i-base|doom_poc[.]wall_column)$'
```

Both tests should pass. They exercise the RD32I interpreter and the wall-column renderer.

Running `cmake --build --preset default` without a target builds the native interpreter and libraries. It works without submodules or downloads. Use `--target check-host` for host tests, a named simulator for a focused RTL run, or [the verify preset](#verify-the-project) for the full regression suite.

To test the Verilog CPU itself, build the simulator and run its program regressions. Its first build downloads and compiles Flex and Verilator under `build/`.

```sh
cmake --build --preset default --target risc-doom-core-sim
ctest --preset default -R '^risc_doom\.core\.(programs|random|coverage)$'
```

For hardware, start with the [Arty A7-100T lights and UART checks](docs/architecture/arty-a7.md), then see [Run Doom on the Arty](#run-doom-on-the-arty). You can test the [DDR3 controller](rtl/memory/xc7_ddr3.v) without a board using `cmake --build --preset default --target check-arty-a7-ddr3`.

For firmware, continue with [Hello World](#run-c-hello-world). To run Doom, follow the [benchmark setup](#benchmark-doom-drawing-directly-to-sram) or [watch the demo on macOS](#watch-the-rd32imd-tp1-simulation). The [project verification guide](#verify-the-project) covers the full test suite.

## Run C Hello World

Firmware uses the pinned LLVM fork. Its first build compiles Clang, the linker and the RD32I runtime from source. The libc header generator needs Python 3 with PyYAML. To keep that dependency local, create a virtual environment under `build/` and point CMake at it.

```sh
git submodule update --init toolchain/llvm-project
python3 -m venv build/venv
build/venv/bin/python -m pip install PyYAML
cmake --preset default -DDOOM_CPU_LIBC_PYTHON="$PWD/build/venv/bin/python"
cmake --build --preset default --target hello-world-c rd32-interpreter
build/targets/rd32-interpreter/rd32-interpreter --profile rd32i-base \
  --stop-on-line 'Hello, world!' build/targets/hello-world-c/hello-world-c.bin
```

The [C application](firmware/examples/hello-world-c/main.c) prints `Hello, world!` through UART0. Build `hello-world-c` for the ROM alone. For the original assembly demo, build `boot-ok-sim` and run `build/targets/boot-ok-sim/app/boot_ok_sim`. With no arguments the launcher reads `build/targets/boot-ok-rom/boot.bin`. Other images live under their own target directories.

## Render a wall

The portable [column renderer](src/doom-poc/) builds as a host library and an RD32I archive. The [wall-poc firmware](firmware/examples/wall-poc/main.c) draws a 64×64 frame into SRAM and prints its Adler-32 checksum over UART.

```sh
cmake --build --preset default --target doom-poc-test wall-poc rd32-interpreter
ctest --preset default -R '^(doom_poc\.wall_column|firmware\.wall-poc)$'
```

Run `cmake --build --preset default --target benchmark-wall-poc` to measure simulated cycles and retired instructions for the background fill, wall projection, and textured column draws. The simulator times the interval between two linked instruction addresses. Texture initialization and checksum reporting run outside it.

## Benchmark Doom drawing directly to SRAM

Set up Python with PyYAML as in [Hello World](#run-c-hello-world), make sure `patch` is on your path, initialize both submodules and reconfigure. Doom targets fetch the Doom v1.9 shareware IWAD on demand and verify its SHA-256 digest. To use a local copy, add `-DDOOM_CPU_SHAREWARE_WAD=/path/to/doom1.wad` to the configure command.

```sh
git submodule update --init toolchain/llvm-project third_party/doomgeneric
cmake --preset default
cmake --build --preset default --target check-doom-index
```

The check renders eight frames on RD32IM. For a longer run or a different core, choose one of these commands.

```sh
cmake --build --preset default --target benchmark-doom-index
cmake --build --preset default --target check-doom-index-rd32i benchmark-doom-index-rd32i
cmake --build --preset default --target check-doom-index-rd32imd benchmark-doom-index-rd32imd
```

The indexed simulation profiles use 8 MiB of ROM for firmware and the shareware IWAD, and 8 MiB of SRAM for engine data and the 320×200 indexed framebuffer.

CMake applies the [renderer loop patch](firmware/examples/doomgeneric/patches/renderer-loop-inputs.patch) under `build/targets/doomgeneric-source/`. The native reference and guest builds use those loop optimizations. The RD32IMD benchmark also checks the D instructions emitted for the renderer and fixed-point routines. The firmware plays DEMO1 and renders one byte per pixel. A native build supplies reference frames and checks their combined SHA-256 against the recorded DEMO1 digest. The quick checks cover eight frames. The benchmark measures 39 intervals across 40 frames, excluding startup and level loading. Divide CPU frequency in hertz by mean Verilator clocks per frame to estimate throughput for the one-cycle ROM and SRAM model. Board DDR3 latency and LCD scanout require separate measurements.

Each successful benchmark publishes `intervals.csv`, `frames.sha256`, and `receipt.json` under `build/targets/<profile>-sim/benchmark/`. The receipt identifies exact input files by SHA-256 and records the memory model, frame window, output hashes, and source checkout state at invocation. Verify a result pair before using its counts.

```sh
python3 tests/firmware/check_doom_index.py --verify-receipt \
  --output build/targets/rd32imd-index-bench-sim/benchmark
```

Pass the original run arguments with `--verify-receipt` to also match a result to specific inputs. The verifier prints the path to the receipt for the exact generation it read. Both data files are in that same directory. A failed run preserves the previous generation.

## Watch the RD32IMD-TP1 simulation

Follow the [benchmark setup](#benchmark-doom-drawing-directly-to-sram) through configuration. You can skip the benchmark runs. Open the continuous RD32IMD-TP1 Doom demo in a macOS framebuffer window and close the window to stop the simulation.

```sh
cmake --build --preset default --target view-doom-index-rd32imd-tp1
```

For TP0 playback, use `view-doom-index-rd32imd-tp`. The live ROM starts with DEMO1, then follows Doom’s repeating demo sequence. During playback, the terminal reports interval averages about once per second. **Clocks/frame** measures guest rendering cost. **MHz @ 35 fps** gives the chip clock needed to sustain Doom’s original frame rate for that interval with the simulated memory timing. **CPI** measures clocks per retired instruction, **TP1 busy** measures the fraction of clocks when setup or pixel processing is active, and **Host fps** measures playback speed on your machine. Timing starts at the first completed frame to exclude boot and level loading.

For a reproducible snapshot, run `cmake --build --preset default --target capture-doom-index-rd32imd-tp`. It uses the 40-frame benchmark ROM and writes `build/targets/rd32imd-tp-index-bench-sim/doom-frame.ppm`. The TP0 capture and playback targets use the same Verilator model. The [launcher](sim/doom-index-bench/launch.py) resolves the guest symbols and supplies the palette. The runner accepts `--framebuffer-window`, `--framebuffer-out IMAGE.ppm`, or both, along with `--palette PALETTE.rgb` (256 RGB triples).

When the firmware retires its frame-ready marker, the simulator can read the completed 320×200 buffer directly from RTL SRAM. The host maps each byte to an RGB triple using the first palette in the shareware IWAD’s `PLAYPAL` lump. This phase uses a fixed palette. The display issues no guest bus transactions.

All memory is local to the simulation. SRAM lives in the SoC model, and the harness serves the firmware and embedded IWAD through the SoC’s one-cycle ROM interface.

### Compare the three arithmetic builds

Build the three simulators and their shared live and benchmark ROMs from the repository root.

```sh
git submodule update --init toolchain/llvm-project third_party/doomgeneric
cmake --preset default
cmake --build --preset default --target doom-index-video
```

On macOS, run `cmake --build --preset default --target <launch-target>` to open the continuous Doom demo. The three cores use the same RD32IMD instruction set, `tp0` peripheral, memory map, and one-cycle ROM and SRAM. Only the multiplier and divider selections differ.

| Multiplier | Divider | macOS launch target |
|---|---|---|
| Iterative radix-2 | Iterative radix-2 | `view-doom-index-rd32imd-multiplier-radix2-tp` |
| Iterative radix-4 Booth | Iterative radix-2 | `view-doom-index-rd32imd-tp` |
| Two-stage Booth | 19-stage pipeline | `view-doom-index-rd32imd-pipelined-final-div19-tp` |

```sh
cmake --build --preset default --target check-doom-index-video
```

The headless check runs one benchmark ROM on all three cores and verifies the 40 native frame hashes and the per-frame retirement counts for intervals 2–40. The timing table is in `build/targets/doom-index-video/replay/table.md`. Each profile's subdirectory contains its receipt, frame hashes, and clock and retirement counts.

## Iterate on firmware with the interpreter

The interpreter runs the same raw ROM as Verilator. Select the firmware's SoC profile to use its memory map, devices, and ISA features.

```sh
cmake --build --preset default --target rd32-interpreter wall-poc
build/targets/rd32-interpreter/rd32-interpreter --profile rd32i-base --stop-on-line 'Wall POC checksum: 3d73ec9c' build/targets/wall-poc/wall-poc.bin
```

UART TX goes to stdout. The LCD consumes the SPI master’s transmitted bytes after DMA reads SRAM. The Verilator LCD reconstructs those bytes from pin transitions. UART RX stays idle and SPI MISO is tied low, as in the headless RTL runner. The interpreter caches decoded ROM instructions. During a stable DMA-status polling loop it advances through SPI byte completions, accounting for the guest instructions skipped. Use Verilator for pipeline timing, arbitration, and cycle benchmarks. Build `check-rd32-interpreter` for the ISA, firmware, DMA, and LCD regressions. The Doom SoC delivers DMA completion and error through its external interrupt.

## Verify the project

For the host suite used in CI, install Node.js 20 or newer and run `cmake --build --preset default --target check-host` after configuring. This exercises the interpreter, renderer, SoC configuration, physical flow fixtures and viewer without submodules or game data.

For the full suite or the [DDR3 controller tests](docs/architecture/arty-a7-ddr3.md#reproduce-the-build-without-a-board), install Autoconf, gperf and `patch`. The first run builds Icarus Verilog for the DDR3 pin simulation. The tests run without an attached Arty.

With both submodules initialized and the default preset configured, run `cmake --build --preset verify`. This builds the test inputs and simulator test providers, runs the four LLVM target suites and the RD32I, RD32IM, and RD32IMD core proofs, then runs CTest across RTL, firmware, Doom, and host tools. Use `ctest --preset default` to replay built tests. Its RTL discovery depends on which simulator targets have been built. The DEF/LEF viewer regression requires Node.js. The physical recovery tests use local fixtures. Build `pong-nangate45` separately for a live route.

## Check firmware

```sh
cmake --build --preset default --target check-firmware
```

This is the default headless firmware gate. Building it uses the RD32 LLVM tools to produce the guest ROMs and the host C++ compiler to build the interpreter. Once those artifacts exist, rerun the suite with `ctest --preset default -L '^firmware(-link)?$'`. The stack reservation test also uses the built RD32I assembler and linker.

For a single driver regression, run `ctest --preset default -R '^firmware[.]dma-lcd$'`. It checks a patterned 128,000-byte DMA transfer through the SPI LCD and the driver's completion message through UART DMA. Build `check-rtl-firmware` for the Verilator firmware, cycle, and pin tests.

## Select RD32IM

The `rd32im` configuration adds the [eight M instructions](docs/isa/risc-doom.md#m-extension-rd32im) to the RD32I core. Build both variants to test the same instruction encodings with the extension enabled and disabled.

```sh
cmake --build --preset default --target risc-doom-core-sim risc-doom-core-rd32im-sim risc-doom-muldiv-sim
ctest --preset default -R '^risc_doom\.(core|muldiv)\.'
```

Select `PROFILE rd32im-base` in a firmware image to compile for M and run its tests on the matching SoC. Clang accepts `--target=rd32i-unknown-none-elf -march=rd32im`. To compare wall rendering on both cores, build `benchmark-wall-poc` and `benchmark-wall-poc-rd32im`.

## Select the Tier 1 D instructions

The `rd32imd-base` and `rd32imd-index-bench` profiles enable M and the three Tier 1 features. Clang accepts `-march=rd32imd` for the full profile and individual features such as `-march=rd32im+dspot+dlbux`. A custom SoC core declares its features once in `MATTR`. The build derives the Clang architecture from that list and passes the list directly to LLVM MC and llc. The instruction [encodings and edge cases](docs/isa/risc-doom.md#d-extension-tier-1) are specified per feature.

The Clang builtins are `__builtin_rd32i_d_fixmul(a, b)`, `__builtin_rd32i_d_fixdiv(a, b)`, `__builtin_rd32i_d_spot(position)`, and `__builtin_rd32i_d_lbux(base, byte_offset)`. The indexed-load builtin reads ordinary memory and the optimizer may eliminate an unused result. Use a volatile byte access in C for MMIO. An executed `d.lbux` always issues its read, including when its destination is r0.

```sh
cmake --build --preset default --target risc-doom-core-rd32imd-sim risc-doom-muldiv-dfix-sim risc-doom-core-rd32imd-proof
cmake --build --preset default --target benchmark-doom-index-rd32imd
```

The historical LSU throughput baseline at `221faae` used LLVM `c11305f23` and the RD32IMD renderer patch. With one-cycle ROM and SRAM responses, Verilator rendered 40 indexed DEMO1 frames matching native Doom. Over intervals 2–40 it averaged **1,465,537.3 clocks per frame**. Frame 18 was the slowest at **1,614,647 clocks** and **892,598 retired instructions**. These intervals cover game logic and rendering to the indexed framebuffer. Display scanout is outside the measurement.

## Run Doom on the Arty

Read the [system diagram and memory map](docs/architecture/arty-a7-soc.md) for the bootable design. Follow the [checkout and board setup](docs/architecture/arty-a7-e1m1.md#run-on-hardware) first. Each test loads a volatile image. Connect the display only as described in the [wiring guide](docs/architecture/arty-a7-lcd.md#connect-and-check-the-panel).

| Goal | Run with `python3 tools/arty/bringup.py` |
|---|---|
| Check [external memory](docs/architecture/arty-a7-ddr3.md) independently. This overwrites all DDR3L. | `ddr3` |
| Check the [ROM loader and first E1M1 frame](docs/architecture/arty-a7-e1m1.md) | `e1m1-smoke`, then `e1m1` |
| Verify [5,026 DEMO1 frames](docs/architecture/arty-a7-demo1.md) headlessly with TP1 or software drawing | `demo1` or `demo1-cpu` |
| Check the [panel and orientation](docs/architecture/arty-a7-lcd.md) | `lcd-bars` |
| Play at full speed and [restart with BTN0](docs/architecture/arty-a7-lcd.md#restart-with-btn0) | `demo1-lcd --play` |
| Play DEMO1 with hardware scaling and measure throughput | `demo1-lcd --timed` |

For per-frame verification, omit both `--timed` and `--play`. Add `--ask-panel` to record a visual observation on an LCD verification or timing run. The [results ledger](docs/results/arty.md) explains how to compare hardware and guest hashes. To exercise the display pipeline without a board, build `check-arty-lcd-demo1`.

### Standalone CPU and SRAM experiments

Build `rd32imd-clock-compare` to compare three load paths using one Doom ROM. The [Arty timing experiment](docs/architecture/arty-a7.md#rd32imd-clock-and-cpi) explains how to read the break-even clock, reproduce the FPGA build and run the 64 KiB SRAM smoke test.

Run `python3 tools/arty/bringup.py pixels` for the [65 MHz SRAM pixel benchmark](docs/architecture/arty-a7.md#sram-pixel-benchmark). It measures packed stores, byte stores and textured spans and columns on a 320×200 index buffer. Build `check-arty-a7-pixels` to verify the ROM without a board.

Build `check-arty-a7-tp1` for the [RD32IMD and TP1 benchmark](docs/architecture/arty-a7.md#tp1-wall-and-floor-jobs). It checks CPU-issued wall and floor jobs with 128 KiB of SRAM at the simulated board pins. Run `python3 tools/arty/bringup.py tp1` for the verified 25 MHz board image. The [shared-clock 65 MHz route](docs/results/arty-bringup.md#shared-clock-timing) missed timing.

## Measure each pipeline optimization

The `history` ladder rebuilds the RD32IMD core one optimization at a time, in the order the project added them. Every rung runs the same Doom ROM, retires the same 845,704.5 instructions per frame over frames 3–10 and matches native Doom's frame hashes. Only the clock count changes.

```sh
cmake --build --preset default --target sweep-microarch-history
```

| Step | Commit | Clocks/frame | CPI | Nangate45 µm² | xc7 LUT / FF (Yosys estimate) |
|---|---|---:|---:|---:|---:|
| Base core | 1698018 | 3,794,138 | 4.486 | 21,071 | 3,494 / 1,980 |
| + Pipelined fetch | 880d1d6 | 3,258,562 | 3.853 | 20,961 | 3,492 / 1,979 |
| + Operand forwarding | 82ea364 | 2,294,463 | 2.713 | 22,063 | 3,844 / 1,982 |
| + Load completion on the response edge | 0cddf29 | 1,938,774 | 2.292 | 22,100 | 3,867 / 1,982 |
| + LSU offer on the issue edge | ed54da0 | 1,583,086 | 1.872 | 21,548 | 3,866 / 1,914 |
| + Redirect target on the WB edge | 3a9d71e | 1,524,151 | 1.802 | 21,546 | 3,869 / 1,914 |
| + Radix-4 Booth multiply | 47c8648 | 1,473,393 | 1.742 | 21,657 | 3,929 / 1,916 |
| + Two data accesses in flight | 1cf33f8 | 1,193,690 | 1.411 | 23,526 | 4,336 / 2,088 |
| + Backward branch prediction | cb89aaf | 1,145,009 | 1.354 | 23,621 | 4,246 / 2,091 |
| Final + 2 KiB I-cache | 255dd16 | 1,934,348 | 2.287 | 46,446 | 5,207 / 2,706 + 32 Kbit RAM |

Clocks are means over frames 3–10 with one-cycle ROM and SRAM. Each step is measured on top of the steps above it, so its saving depends on the order. Forwarding saves most here because the base core stalls every dependent instruction until writeback. The two LSU steps each remove exactly one clock from every data access. The I-cache is direct mapped with one-word lines. About 21% of Doom's instruction fetches miss, and each miss costs about four clocks, so it can only lose against a ROM that already answers in one cycle. Nangate45 area includes the cache's SRAM macro. The xc7 counts exclude it and list its size instead. They come from Yosys `synth_xilinx` without DSP, block RAM or LUT RAM, not from Vivado.

On the RD32IMD SoC with the `tp0` texel peripheral, the indexed Doom benchmark averages **765,506.4 clocks/frame over frames 2–40** with one-cycle ROM and SRAM.

### History ladder with tp0

Build `sweep-microarch-history-tp` to run the tp0 firmware across the same cores. Each rung matches the native frame hashes. The clock and retirement means and CPI below use frames 3–10 with one-cycle ROM and SRAM.

| Core rung | Clocks/frame | Retired/frame | CPI |
|---|---:|---:|---:|
| base | 2,485,345.4 | 527,575.4 | 4.711 |
| fetch | 2,066,933.6 | 527,575.4 | 3.918 |
| forwarding | 1,464,300.4 | 527,575.4 | 2.776 |
| load-bypass | 1,267,857.4 | 527,575.4 | 2.403 |
| lsu-offer | 1,071,414.4 | 527,575.4 | 2.031 |
| redirect | 1,021,053.5 | 527,575.4 | 1.935 |
| booth | 970,295.4 | 527,575.4 | 1.839 |
| outstanding | 837,744.1 | 527,575.4 | 1.588 |
| predict | 807,116.4 | 527,575.4 | 1.530 |
| icache | 1,611,332.8 | 527,575.4 | 3.054 |

The core areas are given in the preceding table. The shared tp0 peripheral occupies 20,272.13 µm² on Nangate45, including its two 64 × 32 colormap RAMs.

## Explore the hardware

Routing requires [the pinned Docker image or a native OpenROAD executable](AGENTS.md#offline-inputs-and-docker). Simulation works without either. Install Node.js 20 or newer for the TP1 viewer anchors and circuit activity tools.

Build `pong-sim` for the Pong RTL tests and macOS Metal viewer. Build `pong-nangate45`, `risc-doom-core-nangate45` (RD32I), or `risc-doom-core-rd32im-nangate45` for a routed DEF bundled with matching LEFs. Open the bundle ZIP in the [layout viewer](tools/viewer/index.html) ([docs](docs/architecture/viewer.md)).

Build `risc-doom-core-rd32i-nangate45-characterization` or `risc-doom-core-rd32imd-nangate45-characterization` to extract timing with the two-SRAM fixture. Each target publishes `timing-receipt.json` beside the viewer bundle. Its `closed` field reports whether the typical-corner analysis passed its clock, constraint, setup, hold, slew, and capacitance checks. A completed analysis with violations still produces a receipt and detailed logs. The receipt binds the routed database, timing models, constraints, extraction rules, timing report, and SPEF by SHA-256.

Build `core-activity` to follow simulated data through the routed base CPU and compose shots in an offline player. Build `core-activity-clip` for the 1080p MP4. See [circuit activity and clip composition](docs/architecture/circuit-activity.md).

See the [project lessons](docs/learning.md), [ISA](docs/isa/risc-doom.md), [memory interface](docs/architecture/memory.md), [freestanding runtime](docs/architecture/rd32i-runtime.md), and [build architecture](AGENTS.md).

### RD32IM with an instruction SRAM

Build `risc-doom-core-rd32im-icache-nangate45` for the routed core and its three matching LEFs. The optional direct-mapped L1 holds 512 instructions (2,048 bytes of instruction data). Each synchronous SRAM row holds one word and its tag. Reset invalidates every row. The backing instruction memory must be immutable between resets. The default cores bypass the cache.

Build `risc-doom-core-rd32im-icache-sim` and run `ctest --preset default -R 'core.rd32im-icache'` for Verilator program, hit, conflict, reset and randomized checks. RTL selects the number of rows with `ICACHE_INDEX_BITS`. The Nangate45 binding supports nine index bits using the pinned 512×64 FakeRAM LEF and Liberty abstracts. The abstract exposes pins and rails, with no transistor-level bitcell artwork.

For an offline build, set `DOOM_CPU_NANGATE45_SOURCE_DIR` to a mirror containing both the standard-cell files and the pinned `lib/fakeram45_512x64.lib` and `lef/fakeram45_512x64.lef` files.

Render the physical target with Pillow installed:

```sh
d=build/targets/risc-doom-core-rd32im-icache-nangate45
tools/scripts/render-sram-layout "$d/risc_doom_core.def" "$d/work/viewer/fakeram45_512x64.lef" "$d/layout.png"
```

### RD32I revision 1.0 die with bond pads

```sh
cmake --build --preset default --target rd32i-rev1-chip-nangate45
```

This 800 × 800 µm layout pairs the history ladder's starting RD32I pipeline
with 16 KiB of on-die SRAM and an 8 MiB external ROM window. The 3.9 FPS
figure is a simulation projection for the early pipeline. The packaged
layout uses the Nangate45 evaluation libraries and modeled bond pads.

Open `rd32i-rev1-chip-nangate45-viewer.zip` in the standard viewer's Die mode.
The build puts the ZIP and the Metal10 artwork GDS under
`build/targets/rd32i-rev1-chip-nangate45/`.
[Revision 1.0 artwork outlines](cmake/platforms/nangate45/artwork/rd32i-revision-1.0.svg)

### RD32IMD-TP1 die with bond pads

Build the full Nangate45 layout with its pad ring, banked SRAM and silicon art.

```sh
cmake --build --preset default --target rd32imd-tp1-chip-nangate45
```

The chip has 512 KiB of on-die SRAM and an 8 MiB external ROM address window.
The simulator's Doom firmware requests a 6 MiB heap. The chip physical build uses
Nangate45 evaluation standard cells, FakeRAM abstractions and modeled RDIO45 pads.
The seal ring is a layout illustration. Fabrication would require qualified
memory and pad cells, a process-qualified seal ring and foundry signoff.

The target writes its DEF, matching LEFs in the viewer ZIP, and the artwork
GDS under `build/targets/rd32imd-tp1-chip-nangate45/`. The revision 1.0
plaque uses the same 307.2 × 281.6 µm outline and Metal10 wordmark geometry
as the RD32I plaque for a same-scale comparison. Its LEF boundary and
routing keepout reserve the site before placement and power routing.
[TP1 artwork outlines](cmake/platforms/nangate45/artwork/rd32imd-tp1-revision-1.0.svg) ·
[Tiny Tapeout silicon art guide](https://tinytapeout.com/guides/creating-silicon-art/)

Build `rd32imd-tp1-chip-nangate45-plan` for the area and pad-count estimate.

### Processor layouts for the video

Build the five layouts with `cmake --build --preset default --target doom-video-layouts`.
The four chips without a texel processor share the 800 × 800 µm die, pad
ring, and 16 KiB SRAM floorplan. The unoptimized cores use the history
ladder's starting pipeline with their respective ISA extensions. The
optimized core uses the shipping RD32IMD pipeline. All five use the same
307.2 × 281.6 µm Metal10 plaque with the matching RISC-DOOM wordmark.

| Video label | Target |
|---|---|
| RD32I (unoptimized) | `rd32i-rev1-chip-nangate45` |
| RD32IM (unoptimized) | `rd32im-unoptimized-chip-nangate45` |
| RD32IMD (unoptimized) | `rd32imd-unoptimized-chip-nangate45` |
| RD32IMD (optimized) | `rd32imd-optimized-chip-nangate45` |
| RD32IMD-TP1 | `rd32imd-tp1-chip-nangate45` |

Each target writes a viewer ZIP with the DEF and matching LEFs under
`build/targets/<target>/`. Open the ZIP in the standard viewer's Die mode.

### Signed instruction-cache layout

The optional `risc-doom-core-rd32im-icache-nangate45-signed` target draws the [RISC-DOOM wordmark](assets/logos/risc-heavy-v2.svg) in Metal10 at the northeast edge. To substitute artwork, configure with `-DDOOM_CPU_SIGNATURE_SVG=/path/to/mark.svg`. Use one SVG path with closed, straight-line contours, either directly under the SVG root or inside one translated group. The signed DEF extends the original die on the north side, preserving all routed geometry. This is a visualization variant. Bond pads, a seal ring and foundry signoff require a chip-level floorplan.

Set `DOOM_CPU_LAYOUT_PYTHON` to a Python interpreter with `klayout==0.30.4.post1` installed. The exporter checks clearance against imported layout layers and verifies metal10 width and spacing. It rereads both the signed DEF and the artwork-only GDS and compares the exported geometry. Open the signed viewer bundle to inspect the mark on metal10.

## Contributing and licensing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the host test suite, formatting and pull requests.

Original RISC-DOOM code and RTL are available under the [MIT license](LICENSE). [Third-party notices](THIRD_PARTY.md) cover the GPL-licensed Doom integration, toolchain, physical libraries and viewer dependencies. Game data is separate and is embedded in generated Doom firmware. This is an independent project unaffiliated with id Software or Bethesda.
