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
| `arty-a7-lights-sim` and `arty-a7-sim` | Verilator drives the 100 MHz pins. The CPU model substitutes a divider for PLL frequency and assumes lock. It checks serial framing and restart during TX. |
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
