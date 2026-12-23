# First boot on the Arty A7-100T

Use a bare **Digilent Arty A7-100T, revision D or E**. Check the label before loading either image. The [100T FPGA](https://digilent.com/shop/arty-a7-100t-artix-7-fpga-development-board/) is `xc7a100tcsg324-1`. The 35T, S7 and Z7 need different builds.

Connect one micro-USB **data** cable to J10. The board's onboard bridge provides JTAG and UART. Leave external probes, shields and Pmods disconnected. Close other programmers and serial terminals. The [reference manual](https://mm.digikey.com/Volume0/opasdata/d220001/medias/docus/781/Arty_A7_RM_Web.pdf) covers USB power, jumpers, the red RESET button and the separate PROG button.

## At the bench

From the configured checkout, run these individually. Only the first command leaves the running FPGA configuration unchanged.

```sh
python3 tools/arty/bringup.py detect
python3 tools/arty/bringup.py lights
python3 tools/arty/bringup.py cpu
```

1. **Detect** must find one XC7A100T (`0x03631093`). The [runner](../../tools/arty/bringup.py) uses the Digilent USB serial for both programming and UART selection. It recognizes the [observed Arty serial prefix](https://forum.digilent.com/topic/21535-arty-a7-board-vivado-20202-labtools-27-2269-no-devices-detected-on-target-localhost3121/) `210319`. Use `--serial SERIAL` to select a confirmed board explicitly. An FPGA ID alone cannot identify the PCB.
2. **Lights** loads the [standalone design](../../rtl/boards/arty_a7_lights.v). One green LED advances from LD4 through LD7 every 168 ms and wraps around. Hold red RESET to light all four. Release it to restart at LD4. The runner also checks a direct RX-to-TX loopback that works independently of the clock. Inspect the lights visually.
3. **CPU** loads the [RD32I board wrapper](../../rtl/boards/arty_a7.v). The [firmware](../../firmware/examples/uart-echo/main.S) writes different patterns to the first and last SRAM words and reads them back. It sends `OK\n` on success, then echoes bytes. A `?` repeats the memory test. A `!` indicates a mismatch and the CPU waits for reset. The runner checks two fresh replies with binary echoes in between at **115200 baud, 8N1**, with flow control off.

For an unattended pass, run `python3 tools/arty/bringup.py all`. It loads both images in order and reopens the UART after each short check. The lights must echo 4,096 bytes. After another three seconds the CPU image loads. It must pass 64 additional SRAM checks and echo 16,320 bytes in alternating ascending and descending blocks. Each CPU block omits `?` because the firmware uses that byte to start a memory check. Wait for the full `OK` line before sending another block. These checks cover the two end words of SRAM. The button, visible light pattern and power cycle require observation.

Each load first builds its checks and bitstream, then uses [openFPGALoader](https://trabucayre.github.io/openFPGALoader/guide/first-steps.html) with `--write-sram`. This temporarily replaces the running design. Power cycling restores the normal boot selection. These commands leave QSPI flash unchanged. CMake builds and CTest never program hardware.

| CPU indicator | Expected behavior |
|---|---|
| LD4 | Heartbeat at about 1.49 Hz while out of reset |
| LD5 | Stays lit after the UART first transmits, clears on reset |
| LD6 | CPU halted, normally off |
| LD7 | Reset active, including the first 5.24 ms after synchronized release |

After the runner exits, open the reported UART port in a terminal with local echo off. Press and release red RESET. Expect one fresh `OK` line and a reply to `?`. Repeat once after a power cycle and reload. Record the revision, FPGA ID, image hashes, observed LEDs and serial output with any failure.

## RD32IMD clock and CPI

The optional `rd32imd-arty` configuration uses 16 KiB of ROM, 64 KiB of block RAM at `0x10000000` and the same UART and LEDs as the base CPU. The [board manifest](../../cmake/designs/ArtyA7.cmake) selects 65 MHz for the PLL, UART and timing constraint. The 100 MHz input drives a ×13, ÷20 PLL. At 65 MHz the UART uses 564 clocks per bit. Reset release takes about 2.02 ms and LD4 toggles every 129 ms.

Build and verify without a board first.

```sh
cmake --preset default
cmake --build --preset default --target check-arty-a7-rd32imd arty-a7-100t-rd32imd
```

Run `python3 tools/arty/bringup.py rd32imd` to load the verified image into volatile FPGA memory. This is separate from `all`. The [self-test](../../firmware/examples/uart-echo/rd32imd.S) writes distinct addresses into four SRAM quarters before reading any of them. It also checks an indexed byte load from the final word, spot extraction, integer multiplication and division, and fixed-point multiplication and division. A mismatch sends `!` and stops. Each `?` reruns the checks. The host reopens the UART and verifies 64 replies and 16,320 echoed bytes.

The [interlocked core](memory.md#micro-architecture-knobs) keeps the SRAM response out of the execute-stage ALU. It stalls a dependent instruction in decode and still forwards the result on the response edge. Registering every LSU response would delay independent memory traffic too.

With both submodules initialized, run the comparison independently of the FPGA build.

```sh
cmake --build --preset default --target rd32imd-clock-compare
cat build/targets/rd32imd-clock-compare/table.md
```

The three Verilator runners use the same indexed DEMO1 ROM. The comparison checks all 40 frame hashes and the retired instruction count in each interval from frames 2–40. It reports total cycles divided by total instructions for CPI. The break-even clock is 52 MHz multiplied by the ratio of candidate to stock cycles per frame.

| Profile | Mean cycles/frame | CPI | MHz to match stock at 52 MHz |
|---|---:|---:|---:|
| Stock RD32IMD | 1,114,636 | 1.352 | 52.00 |
| Registered LSU response | 1,381,198 | 1.675 | 64.44 |
| Interlocked load use | 1,216,978 | 1.476 | 56.77 |

The interlocked core projects to 49.30 frames/s at 60 MHz and 53.41 at 65 MHz. Stock at 52 MHz projects to 46.65 frames/s. The 25% higher clock offsets the 9.18% increase in cycles per frame, for a projected 14.49% throughput gain. These projections assume the benchmark's one-cycle 8 MiB ROM and 8 MiB SRAM and exclude scanout. The on-board firmware exercises the core and on-chip SRAM. It does not run Doom.

The 65 MHz build uses nextpnr seed 4, a placement timing weight of 40, a criticality exponent of 4 and alternate router weights. With that configuration and the RD32IMD self-test ROM, two of eight placements (default seed and seeds 1–7) met 65 MHz. Seed 4 reported 67.24 MHz after routing. Twelve trials at 70 MHz using different seeds and weights fell short. The selected image passed the UART self-tests on an Arty A7-100T. This is a bench result for one device.

When testing another clock, change `ARTY_A7_RD32IMD_CLOCK_MHZ` in the board manifest and rebuild both targets. Inspect `build/targets/arty-a7-100t-rd32imd/route.json` after routing. The PLL supports 25 MHz, 52 MHz and 50–75 MHz in 5 MHz steps. Placement, the ROM image and RTL changes can all affect timing. A failed build may leave a prior bitstream on disk. The runner checks the build result before programming.

## SRAM pixel benchmark

This [ROM](../../firmware/examples/arty-pixels/main.S) runs on the same 65 MHz `rd32imd-arty` configuration. One pass writes 64,000 one-byte palette indices in row-major storage, starting at `0x10000000`. Two 256-byte lookup tables immediately follow the frame in the 64 KiB SRAM. The firmware uses registers for all working state and needs no stack. Neither DDR3 nor TP1 participates.

Run the pin and host checks first. The verbose test prints the duration of a single pass between UART start edges with 10 ns resolution. The separate FPGA target checks timing for this exact ROM.

```sh
cmake --build --preset default --target check-arty-a7-pixels
ctest --preset default -V -R '^arty_a7[.]pixels$'
cmake --build --preset default --target arty-a7-100t-pixels
```

With the board connected, run `python3 tools/arty/bringup.py pixels --trials 3`. This also builds the checks and bitstream, loads volatile FPGA memory and overwrites the on-chip index buffer. The [host](../../tools/arty/pixels.py) times three batches per workload. Each batch runs 512 passes for the scalar and textured loops or 16,384 for the faster packed loop. This keeps each measurement several seconds long. It reports the median, range, useful output MPix/s and fraction of a 35 Hz or 60 Hz frame budget consumed by one pass. One MPix/s equals one decimal MB/s of output here. Texture reads and instruction fetches consume time without adding to the output byte count.

| Command | Inner loop | What it measures |
|---|---|---|
| `W` | Eight word stores, pointer update and loop branch | Streaming precomputed groups of four indices |
| `B` | Byte store, index and pointer increments, loop branch | Scalar output with a branch per pixel |
| `S` | 200 horizontal spans of 320 adjacent pixels | Texture lookup, conditional color lookup and byte store |
| `C` | 320 vertical columns of 200 pixels at stride 320 | Same shader and final image with different traversal and loop lengths |

For spans and columns, the texture coordinate is `(x + 3*y + frame) & 255`. The first indexed load reads a texel. A branch writes zero for texels below 32 and a second indexed load supplies the color for all others. Both paths write one pixel. The trial order is W, S, B, C so the two equivalent images cannot pass by reusing the previous frame.

The ROM waits silently for commands. `?` returns `PIX1\n`. A lowercase workload command runs one pass for simulation. Uppercase runs a complete batch. The reply consists of an echo, a period when the loop finishes, the completed pass count (16 bits) and a checksum of the last frame (32 bits), both little-endian. Starting with `0x811c9dc5`, each little-endian SRAM word updates the checksum to `((checksum ^ word) * 0x01000193) & 0xffffffff`. The count independently catches a truncated batch even when the indices repeat after 256 passes.

The host measures elapsed time between receiving the two markers. USB buffering and host scheduling contribute uncertainty. Table setup, checksum computation and frame transfer are outside the interval. Each trial must return the expected count and checksum. After the last trial of each workload the host requests `r` and compares every byte with an independent frame model. Verified data lands in `build/targets/arty-a7-100t-pixels/benchmark/` as `receipt.json` and four raw index files. A new run replaces the previous outputs on success.

The real-time budget for one full pass is `pass_ms * target_hz / 10` percent. Multiple layers or overdraw increase that cost. These loops omit game logic, wall setup, clipping, display transfer and competing memory clients.

### Measured at 65 MHz

On one Arty A7-100T the 624-byte ROM met timing with placement seed 9 and a 66.45 MHz post-route estimate. The table compares one simulated pass with the median across three hardware batches per mode. The final frame of each batch passed its checksum and all four full readbacks matched the reference.

| Loop | RTL cycles/pixel | Board ms/pass | Output MB/s | Share of 60 Hz budget |
|---|---:|---:|---:|---:|
| Packed words | 0.345 | 0.339 | 188.87 | 2.0% |
| Scalar bytes | 5.001 | 4.906 | 13.04 | 29.4% |
| Textured spans | 12.284 | 12.093 | 5.29 | 72.6% |
| Textured columns | 12.305 | 12.095 | 5.29 | 72.6% |

One full textured pass leaves about 4.57 ms at 60 Hz or 16.48 ms at 35 Hz. The measured difference between span and column medians falls within the observed variation. Use the packed rate only for data already available four pixels at a time.

## External memory

Use the [dedicated DDR3L benchmark](arty-a7-ddr3.md) after these checks. It replaces the CPU image and overwrites all 256 MiB of external memory. The `all` command remains limited to lights and CPU.

## Prepare a checkout

Follow the [host prerequisites](../../README.md#quick-start). The lights test can run without LLVM or either submodule. Only the bitstream targets fetch the [openXC7 package](https://github.com/openXC7/distribution) for Apple Silicon macOS or x86-64 Linux. The normal simulator targets need neither openXC7 nor an attached board.

```sh
cmake --preset default
cmake --build --preset default --target check-arty-a7-lights arty-a7-100t-lights
```

For the CPU, initialize the LLVM fork and configure again. No game data, display, Docker or DDR controller is involved.

```sh
git submodule update --init toolchain/llvm-project
cmake --preset default
cmake --build --preset default --target check-arty-a7 arty-a7-100t
```

For live checks, use openFPGALoader 1.2.0 and pySerial 3.5. The runner prefers `build/toolchain/openFPGALoader/bin/openFPGALoader` and otherwise uses `PATH`. On a fresh Mac, Homebrew provides `openfpgaloader`. If Python lacks pySerial, install it in a local environment.

```sh
python3 -m venv build/toolchain/arty-python
source build/toolchain/arty-python/bin/activate
python3 -m pip install pyserial==3.5
```

## Build and verification boundaries

| Stage | Contract |
|---|---|
| `arty-a7-lights-sim`, `arty-a7-sim` and `arty-a7-rd32imd-sim` | Verilator drives the 100 MHz pins. The CPU model follows the PLL frequency ratio with edges quantized to 5 ns and assumes lock. It checks reset timing, serial framing and restart during TX. |
| `arty-a7-rom` | The shared [base profile](../../cmake/designs/RiscDoomSoc.cmake) supplies 16 KiB each of ROM and SRAM. One little-endian, zero-padded image feeds Verilator and synthesis. The SoC registers the ROM response. |
| `arty-a7-lights-synth` and `arty-a7-synth` | Pinned Yosys maps complete designs to Series 7 resources. SRAM infers block RAM. The CPU PLL multiplies 100 MHz by ten and divides by forty. The UART uses 217 clocks per bit. |
| `arty-a7-100t-lights` and `arty-a7-100t` | nextpnr uses the same [eight pins](../../cmake/platforms/arty-a7/arty-a7-100t.xdc) from [Digilent](https://github.com/Digilent/digilent-xdc/blob/master/Arty-A7-100-Master.xdc). The [packaging check](../../cmake/flows/xc7/verify.py) requires the routed clock to meet its target and compares decoded configuration frames with the packer's input before publishing `build/targets/<target>/<target>.bit`. |

Inspect `route.json` and `route.log` beside each bitstream. openXC7 is an experimental implementation path. The reported frequency is an estimate. The router reports no measured clock-tree delays for this part. Frame comparison checks encoding, with ECC removed by the decoder. Only the real board can confirm the electrical interface and PLL startup.

## Isolate a failure

- **No probe or wrong part** — check power, J10, cable and the board label. Run `openFPGALoader --scan-usb` with the same executable as the runner. A 35T ID (`0x0362d093`) stops the test.
- **Configuration failed** — close other JTAG tools and retry `lights`. Capture INIT and DONE diagnostics before trying a different cable.
- **Lights work but serial fails** — use the second FTDI interface, channel B. On macOS the path usually ends with the board serial followed by `1` or `B`. The `0` or `A` interface is JTAG. If detection is ambiguous, pass `--port` with the actual UART path. Opening the port can reset the CPU if JP2 is fitted. Check the raw loopback first.
- **A Digilent GPIO demo menu appears** — the factory image is active. Reload with `python3 tools/arty/bringup.py all`. Use red RESET to restart the CPU. PROG reloads the board's boot image.
- **Loopback passes but the CPU stays quiet** — inspect LD7, LD4 and LD6, release RESET and send `?`. Keep the two images separate to isolate the board clock and wiring from the PLL, ROM and CPU.
