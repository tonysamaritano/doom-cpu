# DEMO1 on the Pico-LCD-1.3

The `arty-a7-100t-lcd` image adds a write-only [Waveshare Pico-LCD-1.3](https://www.waveshare.com/wiki/Pico-LCD-1.3) to the [Arty A7-100T system](arty-a7-soc.md). It runs the [DEMO1](arty-a7-demo1.md) guest at 65 MHz with TP1 at 25 MHz. The original `demo1` mode leaves the display pins unused and measures game logic and rendering without display transfers.

## Connect and check the panel

Use the bare display with passive headers and no Pico installed. Disconnect USB and any other power source before wiring. With the Arty USB connector at the top, use the Arduino digital row nearest the Pmods. IO8 is immediately above the gap. On the display, the physical numbers below refer to the [Pico connector](https://files.waveshare.com/upload/b/bf/Pico-LCD-1.3_SchDoc.pdf). Pin 1 is at the end marked USB on the underside. The [pin constraints](../../cmake/platforms/arty-a7/arty-a7-100t-lcd.xdc) follow the [Arty rev D/E master XDC](https://github.com/Digilent/digilent-xdc/blob/master/Arty-A7-100-Master.xdc).

| Arty header | FPGA pin | LCD signal | Pico label | Physical pin |
|---|---|---|---|---:|
| IO8 | N15 | Reset, active low | GP12 | 16 |
| IO9 | M16 | Data / command | GP8 | 11 |
| IO10 | V17 | Chip select, active low | GP9 | 12 |
| IO11 | U18 | Serial data in | GP11 | 15 |
| IO12 | R17 | Backlight enable | GP13 | 17 |
| IO13 | P17 | Serial clock | GP10 | 14 |
| GND | | Ground | GND | 38 |
| G above IO13 | | Optional additional clock return | GND | 13 |
| 5V0 | | Regulator input | VSYS | 39 |

Use one supply. If the breadboard already has VSYS and ground links, check their continuity and polarity with power off. Only VSYS takes 5 V. Signals use 3.3 V. Leave VBUS, 3V3, buttons and joystick disconnected. Keep the clock and data jumpers short.

```sh
python3 tools/arty/bringup.py lcd-bars
python3 tools/arty/bringup.py demo1-lcd --frames 40
python3 tools/arty/bringup.py demo1-lcd
python3 tools/arty/bringup.py demo1-lcd --timed
```

The loader checks and programs volatile FPGA SRAM, then uploads a guest to DDR. The first command sends eight bars at 8.125 MHz. Look for white, yellow, cyan, green, magenta, red, blue and black from left to right, a black square with a white center at top left, and 30 black rows above and below. The UART check compares all 64,000 source indices. The panel has no readback path. Visual inspection checks the actual wiring, orientation and colors.

## Display controls

`demo1-lcd` defaults to `--lcd-mode classic --lcd-speed fast`. Pixel speeds are `slow` (8.125 MHz), `medium` (16.25 MHz) and `fast` (32.5 MHz). Initialization, window commands and their parameters always use 8.125 MHz. The [shifter](../../rtl/peripherals/spi/spi_byte.v) latches its divider at the start of each byte, including the final RAMWR command before the pixel stream. If fast clocking is unreliable on jumpers, first try `--lcd-speed medium` at the same resolution. The `small` window reduces the number of transmitted pixels.

| Mode | Window | Top left | Source sampling |
|---|---|---|---|
| `classic` | 240 × 180 | (0, 30) | Entire frame at 4:3 |
| `native` | 240 × 150 | (0, 45) | Entire frame at 8:5 |
| `small` | 160 × 120 | (40, 60) | Entire frame at 4:3 |
| `crop` | 240 × 200 | (0, 20) | Unscaled columns 40–279 |

Without `--timed`, the host checks every source frame digest and reads the full buffer at frames 1, 40 and the end. Expect short pauses during readback. With `--timed`, the guest runs without host pacing and the host checks the final buffer. The last frame stays on screen when the recording ends.

The [LCD guest](../../firmware/examples/doomgeneric/benchmark_platform.c) accepts an optional byte matching the configuration register before the [UART playback request](arty-a7-demo1.md#uart-playback-protocol). Omitting the byte selects classic at fast speed. It waits for the first and last transfers to finish before sending those UART markers. This excludes panel initialization from the mean and includes the final transmission. Intermediate markers indicate a completed snapshot. Each run saves receipts under `build/targets/arty-demo1-game-lcd/hardware/<mode>-<speed>/`.

## Data path

1. Doom draws into the persistent [320 × 200 index buffer](arty-a7-demo1.md#graphics-sram-layout) at `0x10040000`. Firmware waits for [TP1 idle](texel-pipeline.md#arty-submission-and-ownership) with `tp_fence()` before reading PRESENT. The hardware does not check TP1 busy on PRESENT.
2. [The graphics bridge](../../rtl/soc/arty_graphics.v) waits for the previous transfer to finish and sends PRESENT through the same FIFO as graphics writes. At acceptance the CPU side latches the mode and speed and begins copying the 256-entry staging palette. Neither the configuration nor the palette write needs to cross into the graphics domain.
3. At the FIFO head the [snapshot engine](../../rtl/soc/arty_lcd.v) uses the CPU port of graphics SRAM for 16,000 consecutive word reads. It depends on unconditional grants for requester zero and one-cycle read returns. The copy takes 0.64 ms at 25 MHz, excluding queue and handshake delays. The synchronized reply after the last write hands the 64 KiB dual-clock snapshot to the CPU domain. PRESENT returns once the snapshot and palette are ready.
4. Doom can now change the live framebuffer, mode and staging palette while SPI reads the snapshot. Only one snapshot exists. The next PRESENT blocks if SPI is still busy. The live buffer retains unchanged HUD pixels. The LCD guest converts PLAYPAL entries to RGB565 in `I_SetPalette` so damage flashes take effect on the next snapshot.
5. The scaler samples output coordinates relative to the window origin. For scaled windows it uses `floor(x × 320 / width)` and `floor(y × 200 / height)`, then looks up the selected index in the captured palette. Crop mode uses `(x + 40, y)`. The [controller](../../rtl/peripherals/spi/pico_lcd.v) initializes the ST7789VW on the first frame, clears the full panel on startup or a window change and sends each RGB565 pixel high byte first in SPI mode 0. The backlight turns on after the first complete image.

### Register contract

The [LCD registers](../../firmware/examples/arty-e1m1-boot/lcd.h) start at `0x400000a0`. All accesses require an aligned full word. Unsupported directions, masks, speeds or set reserved bits fault before any side effect.

| Offset | Read | Write |
|---|---|---|
| 0 | Bit 0 set when idle | Bits 1:0 select the mode in table order. Bits 3:2 select slow, medium or fast (0, 1 or 2). |
| 4 | Fault | Bits 23:16 are the palette index. Bits 15:0 hold RGB565, red high. |
| 8 | PRESENT blocks through snapshot and returns zero | Fault |
| 12 | Completed transfers since reset, modulo 2³² | Fault |

Idle and the transfer counter describe the local transmitter. A completed transfer means chip select has returned high after all bytes left the FPGA. The panel provides no acknowledgment or tearing-effect signal. The snapshot keeps the transmitted frame consistent, but the panel can refresh during a write.

Shared reset cancels the copy and transmission, releases chip select, turns off the backlight and resets the panel. The configuration returns to zero (classic, slow) and the transfer count clears. Reinitialize all palette entries in use before the first PRESENT. The demo loads all 256.

## Simulate without hardware

```sh
cmake --build --preset default --target check-arty-lcd
cmake --build --preset default --target check-arty-lcd-demo1
cmake --build --preset default --target benchmark-arty-lcd-demo1
```

The short check includes board lint, the SPI receiver, reset and ordering tests, and the real bars image on the SoC. The DEMO1 check verifies three frame digests and compares every pixel sampled at the SPI pins on the first frame against the native indexed frame and IWAD palette. The raw 240 × 240 RGB565 capture is in `build/targets/arty-lcd-game-sim/frame-1.rgb565`, high byte first. The benchmark measures 40 frames in simulation. These tests cannot establish electrical timing through jumper wires.

## Arty A7-100T results

The board uses seed 1. All three placements of netlist `f047d7f55968` passed the clock and crossing checks. These are routed frequency estimates in MHz. The CPU, DDR controller and graphics clocks remain at 65, 83.33 and 25 MHz.

| Seed | CPU | DDR controller | Graphics |
|---:|---:|---:|---:|
| 1 | 69.54 | 94.65 | 38.82 |
| 2 | 71.81 | 84.16 | 38.76 |
| 3 | 66.09 | 85.69 | 38.61 |

Seed 1 uses 15,383 LUTs, 8 DSPs, 116 RAMB36 and 20 RAMB18. That leaves nine of 135 equivalent 36 Kb blocks. The snapshot and palette add 17 equivalents over the [headless build](arty-a7-demo1.md#early-scratch-and-ddr-loads).

On the first prototype, clocking both commands and pixels at 32.5 MHz produced a black screen with the backlight still on while UART frame markers continued. The same board and wiring displayed the entire demo at 16.25 MHz. All 5,026 digests and all 64,000 bytes at frames 1, 40 and 5,026 matched the reference on that run. This is why the driver now separates command and pixel rates.

With 8.125 MHz commands and 32.5 MHz pixels, the full 240 × 180 demo stayed visible through the last frame. The timed run used bitstream `c0bb8a2e9e85` and guest `2c0ab7596dba`. All 64,000 final indices matched the native reference. The headless row uses the [previous TP1 measurement](arty-a7-demo1.md#cpu-only-comparison) on the same board.

| TP1 output | 5,025 intervals | Mean frame time | Frames/s |
|---|---:|---:|---:|
| Headless | 112.242 s | 22.34 ms | 44.77 |
| LCD, classic, fast | 130.363 s | 25.94 ms | 38.55 |

Displaying each frame added 3.61 ms on average. The mean is below the 28.57 ms budget for 35 frames/s. The timing run does not measure individual frame deadlines or the panel's internal refresh rate.
