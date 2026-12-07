# doom-cpu

RISC-DOOM is a custom 32-bit CPU targeting Doom. The repository contains the Verilog core and SoC, its LLVM toolchain, freestanding firmware, and host simulators.

## Run C Hello World

From the repository root, initialize the pinned LLVM fork once. The LLVM libc header generator requires Python 3 with PyYAML.

```sh
git submodule update --init toolchain/llvm-project
cmake --preset default
cmake --build --preset default --target hello-world-c rd32-interpreter
build/targets/rd32-interpreter/rd32-interpreter --profile rd32i-base \
  --stop-on-line 'Hello, world!' build/targets/hello-world-c/hello-world-c.bin
```

The [C application](firmware/examples/hello-world-c/main.c) prints `Hello, world!` through UART0. Build `hello-world-c` for the ROM alone, or `boot-ok-sim` for the original assembly demo and its no-argument launcher.

## Render a wall

The portable [column renderer](src/doom-poc/) builds as a host library and an RD32I archive. The [wall-poc firmware](firmware/examples/wall-poc/main.c) draws a 64×64 frame into SRAM and prints its Adler-32 checksum over UART.

```sh
cmake --build --preset default --target doom-poc-test wall-poc rd32-interpreter
ctest --preset default -R '^(doom_poc\.wall_column|firmware\.wall-poc)$'
```

Run `cmake --build --preset default --target benchmark-wall-poc` to measure simulated cycles and retired instructions for the background fill, wall projection, and textured column draws. The simulator times the interval between two linked instruction addresses. Texture initialization and checksum reporting run outside it.

## Boot Doom on RD32IM

```sh
git submodule update --init toolchain/llvm-project third_party/doom_tiny
cmake --preset default
cmake --build --preset default --target check-doom-e1m1
```

Run `cmake --build --preset default --target view-doom-demo` on macOS to watch the shareware DEMO1 recording play on the SPI LCD. The functional emulator runs the recorded inputs from the unchanged RD32IM firmware image and presents each completed LCD transaction at Doom’s 35 tics per second. Close the window to stop early. For a headless eight-frame playback regression, build `check-doom-demo`.

The firmware renders the first frame of E1M1 using the pinned compact engine and its shareware WHX. The simulated SoC provides 4 MiB of flash and 512 KiB of SRAM. DMA streams the 320×200 RGB565 frame to a simulated SPI LCD. CTest compares the LCD pixels with both the SRAM image and the recorded E1M1 digest. The capture is `build/targets/doom-e1m1/e1m1.ppm`.

On macOS, run `cmake --build --preset default --target view-doom-e1m1` to watch the simulated LCD. Its pixels come from MOSI, sampled on rising SCLK edges while CS is active.

```sh
build/targets/rd32im-doom-sim/app/rd32i_sim --cycles 40000000 \
  --spi-lcd --framebuffer-window \
  --stop-on-line 'DOOM E1M1 FRAME READY' build/targets/doom-e1m1/doom-e1m1.bin
```

For headless capture, use `--framebuffer-out frame.ppm` in place of `--framebuffer-window`. The `check-doom-rd32im` target tests the standalone engine archive and its M instructions.

During demo playback the CPU renders the next indexed frame while DMA streams the current RGB565 buffer. An interrupt handler saves the DMA result. Before reusing the buffer, firmware issues one blocking DMA read and releases SPI chip select after the final bit.

The Doom SoC also supports SRAM-to-SPI and SRAM-to-UART transmit DMA, including high-byte-first RGB565 output. [Register map and firmware sequence](docs/architecture/spi-dma.md)

## Benchmark Doom drawing directly to SRAM

The `rd32i-index-bench` and `rd32im-index-bench` test SoCs use the same memory timing, 4 MiB of ROM for code and game assets, and 512 KiB of work SRAM. The linker reserves 64,000 bytes at `0x10060000` for a 320×200 framebuffer with one palette index per pixel. Tiny Doom retains its two 320×168 work planes in SRAM. Gameplay draws the view and overlays directly into the single output framebuffer. Both profiles omit UART, SPI and DMA. RD32I uses software multiply and divide. RD32IM enables the M execution unit.

```sh
# RD32I
cmake --build --preset default --target check-doom-index-rd32i benchmark-doom-index-rd32i

# RD32IM
cmake --build --preset default --target check-doom-index benchmark-doom-index
```

The quick check validates eight frames. The full benchmark checks all 40 frames against reference pixel hashes and writes 39 frame intervals to `build/targets/<profile>-sim/benchmark/intervals.csv`. Verilator counts core clocks and retired instructions between completed gameplay frames, including game logic, rendering and overlays. The first frame establishes the starting point, excluding boot and level loading. To estimate frames per second at a given CPU frequency, divide clock frequency in hertz by mean cycles per frame. This measures execution with the simulated SRAM and ROM timing.

## Iterate on firmware with the interpreter

The interpreter runs the same raw ROM as Verilator. Select `rd32i-base`, `rd32im-base`, `rd32im-doom`, `rd32i-index-bench`, or `rd32im-index-bench` to use that SoC's memory map, devices, and M feature setting.

```sh
cmake --build --preset default --target rd32-interpreter doom-demo
build/targets/rd32-interpreter/rd32-interpreter --profile rd32im-doom \
  --stop-on-line 'DEMO1 FRAME 8' --frame-out build/targets/rd32-interpreter/frame8.ppm \
  build/targets/doom-demo/doom-demo.bin
```

UART TX goes to stdout. The LCD consumes the SPI master’s transmitted bytes after DMA reads SRAM. The Verilator LCD reconstructs those bytes from pin transitions. UART RX stays idle and SPI MISO is tied low, as in the headless RTL runner. The interpreter caches decoded ROM instructions. During a stable DMA-status polling loop it advances through SPI byte completions, accounting for the guest instructions skipped. Use Verilator for pipeline timing, arbitration, and cycle benchmarks. Build `check-rd32-interpreter` for the ISA, firmware, DMA, and LCD regressions. The Doom SoC delivers DMA completion and error through its external interrupt.

To time recorded playback without dumping frames, run the same command with `--spi-lcd --max-steps 60000000000 --stop-on-line 'DEMO1 COMPLETE'` in place of the frame-8 options. The runner reports complete LCD frames. The recording advances one game tic per frame at 35 tics per game second. For a live macOS window, use `--lcd-window --frame-rate 35` in place of `--spi-lcd`. The demo supplies the player input.

## Verify the project

With both submodules initialized and the default preset configured, run `cmake --build --preset verify`. This builds the test inputs, runs the four LLVM target suites and both core proofs, then runs CTest across RTL, firmware, Doom, and host tools. The DEF/LEF viewer regression requires Node.js. The physical recovery tests use local fixtures. Build `pong-nangate45` separately for a live route.

## Check firmware

```sh
cmake --build --preset default --target check-firmware
```

This is the default headless firmware gate. Building it uses the RD32 LLVM tools to produce the guest ROMs and the host C++ compiler to build the interpreter. Once those artifacts exist, rerun the suite with `ctest --preset default -L '^firmware$'`. Execution needs only the interpreter, the ROMs, and CMake/CTest.

For a single driver regression, run `ctest --preset default -R '^firmware[.]dma-lcd$'`. It checks a patterned 128,000-byte DMA transfer through the SPI LCD and the driver's completion message through UART DMA. Build `check-rtl-firmware` for the Verilator firmware, cycle, and pin tests. Build `check-doom-demo` to compare both runners' frame-8 captures against the same reference.

## Select RD32IM

The `rd32im` configuration adds the [eight M instructions](docs/isa/risc-doom.md#m-extension-rd32im) to the RD32I core. Build both variants to test the same instruction encodings with the extension enabled and disabled.

```sh
cmake --build --preset default --target risc-doom-core-sim risc-doom-core-rd32im-sim risc-doom-muldiv-sim
ctest --preset default -R '^risc_doom\.(core|muldiv)\.'
```

Select `PROFILE rd32im-base` in a firmware image to compile for M and run its tests on the matching SoC. Clang accepts `--target=rd32i-unknown-none-elf -march=rd32im`. To compare wall rendering on both cores, build `benchmark-wall-poc` and `benchmark-wall-poc-rd32im`.

## Explore the hardware

Build `pong-sim` for the Pong RTL tests and macOS Metal viewer. Build `pong-nangate45`, `risc-doom-core-nangate45` (RD32I), or `risc-doom-core-rd32im-nangate45` for a routed DEF bundled with matching LEFs. Open the bundle’s extracted files in the [layout viewer](tools/html/index.html).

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

The optional `risc-doom-core-rd32im-icache-nangate45-signed` target imports the [2016 DOOM series vector](https://commons.wikimedia.org/wiki/File:Doom_%E2%80%93_Game%E2%80%99s_logo.svg), credited to id Software and Bethesda. The [vendored SVG](cmake/platforms/nangate45/artwork/doom.svg) supplies the contours. Metal10 strokes sample the silhouette in a field of isolated squares at the northeast edge. The signed DEF extends the original die on the north side, preserving all routed geometry. This is a visualization variant. Bond pads, a seal ring and foundry signoff require a chip-level floorplan.

Set `DOOM_CPU_LAYOUT_PYTHON` to a Python interpreter with `klayout==0.30.4.post1` installed. The exporter supports the vendored SVG’s translated straight-line contours, checks clearance against imported layout layers and checks metal10 width and spacing. It rereads both the signed DEF and the artwork-only GDS and compares the exported geometry. Open the signed viewer bundle to inspect the mark on metal10.
