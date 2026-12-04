# doom-cpu

RISC-DOOM is a custom 32-bit CPU targeting Doom. The repository contains the Verilog core and SoC, its LLVM toolchain, freestanding firmware, and host simulators.

## Run C Hello World

From the repository root, initialize the pinned LLVM fork once. The LLVM libc header generator requires Python 3 with PyYAML.

```sh
git submodule update --init toolchain/llvm-project
cmake --preset default
cmake --build --preset default --target hello-world-c rd32i-sim
build/targets/rd32i-sim/app/rd32i_sim build/targets/hello-world-c/hello-world-c.bin
```

The [C application](firmware/examples/hello-world-c/main.c) prints `Hello, world!` through UART0. Build `hello-world-c` for the ROM alone, or `boot-ok-sim` for the original assembly demo and its no-argument launcher.

## Render a wall

The portable [column renderer](src/doom-poc/) builds as a host library and an RD32I archive. The [wall-poc firmware](firmware/examples/wall-poc/main.c) draws a 64×64 frame into SRAM and prints its Adler-32 checksum over UART.

```sh
cmake --build --preset default --target doom-poc-test wall-poc rd32i-sim
ctest --preset default -R '^(doom_poc\.wall_column|firmware\.wall-poc)$'
```

Run `cmake --build --preset default --target benchmark-wall-poc` to measure simulated cycles and retired instructions for the background fill, wall projection, and textured column draws. The simulator times the interval between two linked instruction addresses. Texture initialization and checksum reporting run outside it.

## Boot Doom on RD32IM

```sh
git submodule update --init toolchain/llvm-project third_party/doom_tiny
cmake --preset default
cmake --build --preset default --target check-doom-e1m1
```

The firmware renders the first frame of E1M1 using the pinned compact engine and its shareware WHX. The simulated SoC provides 4 MiB of flash and 512 KiB of SRAM. CTest captures the 320×200 RGB565 framebuffer and checks the image digest. The capture is `build/targets/doom-e1m1/e1m1.ppm`.

On macOS, run `cmake --build --preset default --target view-doom-e1m1` to watch the framebuffer. Other firmware can use the same simulator options. Supply the SRAM byte address, width and height in pixels, row stride in bytes, and pixel format. For example:

```sh
build/targets/rd32im-doom-sim/app/rd32i_sim --cycles 40000000 \
  --framebuffer 0x10060000 320 200 640 rgb565 --framebuffer-window \
  --stop-on-line 'DOOM E1M1 FRAME READY' build/targets/doom-e1m1/doom-e1m1.bin
```

For headless capture, use `--framebuffer-out frame.ppm` in place of `--framebuffer-window`. The `check-doom-rd32im` target tests the standalone engine archive and its M instructions.

The Doom SoC also supports SRAM-to-SPI and SRAM-to-UART transmit DMA, including high-byte-first RGB565 output. [Register map and firmware sequence](docs/architecture/spi-dma.md)

## Check firmware

```sh
cmake --build --preset default --target check-firmware
```

The gate builds its inputs and runs the firmware regressions on the simulated SoC. The LLVM suites have separate targets: `check-rd32i-mc`, `check-rd32i-link`, `check-rd32i-codegen` and `check-rd32i-clang`.

## Select RD32IM

The `rd32im` configuration adds the [eight M instructions](docs/isa/risc-doom.md#m-extension-rd32im) to the RD32I core. Build both variants to test the same instruction encodings with the extension enabled and disabled.

```sh
cmake --build --preset default --target risc-doom-core-sim risc-doom-core-rd32im-sim risc-doom-muldiv-sim
ctest --preset default -R '^risc_doom\.(core|muldiv)\.'
```

Select `PROFILE rd32im-base` in a firmware image to compile for M and run its tests on the matching SoC. Clang accepts `--target=rd32i-unknown-none-elf -march=rd32im`. To compare wall rendering on both cores, build `benchmark-wall-poc` and `benchmark-wall-poc-rd32im`.

## Explore the hardware

Build `pong-sim` for the Pong RTL tests and macOS Metal viewer. Build `pong-nangate45`, `risc-doom-core-nangate45` (RD32I), or `risc-doom-core-rd32im-nangate45` for a routed DEF bundled with matching LEFs. Open the bundle’s extracted files in the [layout viewer](tools/html/index.html).

See the [project lessons](docs/learning.md), [ISA](docs/isa/risc-doom.md), [memory interface](docs/architecture/memory.md), [freestanding runtime](docs/architecture/rd32i-runtime.md), and [build architecture](AGENTS.md).
