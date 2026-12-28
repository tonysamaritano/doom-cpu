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

The loader checks and programs volatile FPGA SRAM, then uploads a guest to DDR. The first command sends eight bars at 8.125 MHz. Look for white, yellow, cyan, green, magenta, red, blue and black from left to right, a black square with a white center at top left, and 30 black rows above and below. The UART check compares all 64,000 source indices. The panel has no readback path. Visual inspection checks the actual wiring, orientation and colors. Add `--ask-panel` to `lcd-bars` or `demo1-lcd` to [record what you saw](../results/arty.md#read-a-new-run). Without an observation the result stays unknown.

## Restart with BTN0

```sh
python3 tools/arty/bringup.py demo1-lcd --play
```

The loader verifies the DDR upload, starts the full 5,026-frame recording and exits. Keep the Arty powered. **Press BTN0 on the Arty** during playback or while the last frame is on screen to jump back to frame 1. Holding it requests one restart. Release it before pressing again. The red RESET button returns to the bootloader and requires another upload.

Playback runs without host acknowledgments or a 35 Hz cap. The LCD uses fast pixels at 32.5 MHz and commands at 8.125 MHz. The default window is `classic`. Add `--lcd-mode small` to reduce the time spent transferring pixels. Replays retain the selected window. Use `--timed` separately for benchmark receipts.

During verification or timing, a press waits until the host has read the entire last frame and confirmed completion. The next run always uses the full recording at fast speed, even after a 40-frame check.

## Display controls

`demo1-lcd` defaults to `--lcd-mode classic --lcd-speed fast`. Pixel speeds are `slow` (8.125 MHz), `medium` (16.25 MHz) and `fast` (32.5 MHz). Initialization, window commands and their parameters always use 8.125 MHz. The [shifter](../../rtl/peripherals/spi/spi_byte.v) latches its divider at the start of each byte, including the final RAMWR command before the pixel stream. If fast clocking is unreliable on jumpers, first try `--lcd-speed medium` at the same resolution. The `small` window reduces the number of transmitted pixels.

| Mode | Window | Top left | Source sampling |
|---|---|---|---|
| `classic` | 240 × 180 | (0, 30) | Entire frame at 4:3 |
| `native` | 240 × 150 | (0, 45) | Entire frame at 8:5 |
| `small` | 160 × 120 | (40, 60) | Entire frame at 4:3 |
| `crop` | 240 × 200 | (0, 20) | Unscaled columns 40–279 |

Without `--timed`, the host checks every source frame digest and reads the full buffer at frames 1, 40 and the end. Expect short pauses during readback. With `--timed`, the guest runs without host pacing and the host checks the final buffer. The last frame stays on screen when the recording ends.

The [LCD guest](../../firmware/examples/doomgeneric/benchmark_platform.c) accepts an optional byte matching the configuration register before the [UART playback request](arty-a7-demo1.md#uart-playback-protocol). Omitting the byte selects classic at fast speed. It waits for the first and last transfers to finish before sending those UART markers. This excludes panel initialization from the mean and includes the final transmission. Intermediate markers indicate a completed snapshot. Playback results live under `build/targets/arty-demo1-game-lcd/hardware/<mode>-<speed>/{verify,timed}/`. A 40-frame run adds `-40` to the final directory name.

## Data path

1. Doom draws into the persistent [320 × 200 index buffer](arty-a7-demo1.md#graphics-sram-layout) at `0x10040000`. Firmware waits for [TP1 idle](texel-pipeline.md#arty-submission-and-ownership) with `tp_fence()` before reading PRESENT. The hardware does not check TP1 busy on PRESENT.
2. [The graphics bridge](../../rtl/soc/cached_graphics.v) waits for the previous transfer to finish and sends PRESENT through the same FIFO as graphics writes. At acceptance the CPU side latches the mode and speed and begins copying the 256-entry staging palette. The [palette proof](../../tests/rtl/arty_graphics/formal/palette_properties.svh) checks that PRESENT holds the port until the copy address wraps to zero. Reset also clears the address.
3. At the FIFO head the [snapshot engine](../../rtl/soc/lcd_controller.v) uses the CPU port of graphics SRAM for 16,000 consecutive word reads. It depends on unconditional grants for requester zero and one-cycle read returns. The copy takes 0.64 ms at 25 MHz, excluding queue and handshake delays. The synchronized reply after the last write hands the 64 KiB dual-clock snapshot to the CPU domain. PRESENT returns once the snapshot and palette are ready.
4. Doom can now change the live framebuffer, mode and staging palette while SPI reads the snapshot. Only one snapshot exists. The next PRESENT blocks if SPI is still busy. The live buffer retains unchanged HUD pixels. The LCD guest converts PLAYPAL entries to RGB565 in `I_SetPalette` so damage flashes take effect on the next snapshot.
5. The scaler samples output coordinates relative to the window origin. For scaled windows it uses `floor(x × 320 / width)` and `floor(y × 200 / height)`, then looks up the selected index in the captured palette. Crop mode uses `(x + 40, y)`. The [controller](../../rtl/peripherals/spi/pico_lcd.v) initializes the ST7789VW on the first frame, clears the full panel on startup or a window change and sends each RGB565 pixel high byte first in SPI mode 0. The backlight turns on after the first complete image.

### Register contract

The [LCD registers](../../firmware/examples/arty-game-boot/lcd.h) start at `0x400000a0`. All accesses require an aligned full word. Unsupported directions, masks, speeds or set reserved bits fault before any side effect.

| Offset | Read | Write |
|---|---|---|
| 0 | Bit 0 indicates idle. Bit 1 indicates a pending BTN0 press. | Bits 1:0 select the mode in table order. Bits 3:2 select slow, medium or fast (0, 1 or 2). A valid write acknowledges BTN0. |
| 4 | Fault | Bits 23:16 are the palette index. Bits 15:0 hold RGB565, red high. |
| 8 | PRESENT blocks through snapshot and returns zero | Fault |
| 12 | Completed transfers since reset, modulo 2³² | Fault |

Idle and the transfer counter describe the local transmitter. A completed transfer means chip select has returned high after all bytes left the FPGA. The panel provides no acknowledgment or tearing-effect signal. The snapshot keeps the transmitted frame consistent, but the panel can refresh during a write.

The LCD image connects [BTN0 on D9](https://github.com/Digilent/digilent-xdc/blob/master/Arty-A7-100-Master.xdc) to a two-stage synchronizer in the CPU domain. The [graphics bridge](../../rtl/soc/cached_graphics.v) requires 10 ms of stable input on both press and release. Status reads preserve the request through drawing and LCD transfers. Multiple presses before acknowledgment coalesce. A new press on the acknowledgment edge wins.

The guest finishes the current tic, fences TP1 and waits for the last transfer. It restores initialized data and clears BSS from the guest startup routine, clears the live indices and starts Doom with the original WAD still in DDR. The panel and transfer counter keep running. Each replay checks transfer counts relative to its own starting value.

Shared reset cancels the copy and transmission, releases chip select, turns off the backlight and resets the panel. The configuration returns to zero (classic, slow) and the transfer count and pending press clear. Reinitialize all palette entries in use before the first PRESENT. The demo loads all 256.

## Simulate without hardware

```sh
cmake --build --preset default --target check-arty-lcd
cmake --build --preset default --target check-arty-lcd-demo1
cmake --build --preset default --target check-arty-lcd-replay
cmake --build --preset default --target benchmark-arty-lcd-demo1
```

The short check includes board lint, the SPI receiver, reset and ordering tests, and the real bars image on the SoC. The DEMO1 check verifies three frame digests and compares every pixel sampled at the SPI pins on the first frame against the native indexed frame and IWAD palette. The raw 240 × 240 RGB565 capture is in `build/targets/arty-lcd-game-sim/frame-1.rgb565`, high byte first. The benchmark measures 40 frames in simulation. These tests cannot establish electrical timing through jumper wires.

The replay check drives BTN0 in the SoC simulation during standalone playback and a host check. It compares native digests, first-frame colors, transfer counts and SPI speed across restarts without a second preload. Use `check-arty-lcd-replay-full` to exercise the last-frame wait after all 5,026 frames.

The [board ledger](../results/arty.md#demo1-on-2026-12-23) pairs each timed run with its hardware and panel observation. The [LCD playback measurements](../results/arty-games.md#lcd-playback) record routing margins and the panel observations behind the separate command and pixel rates.
