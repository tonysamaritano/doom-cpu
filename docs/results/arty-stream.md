# Indexed Ethernet on the Arty A7-100T

The clocks are 65 MHz CPU, 83⅓ MHz DDR and 25 MHz graphics. Rates above 35 FPS describe unpaced TP1 throughput. The interactive guest runs at 35 tics/s. Hashes below are SHA-256 prefixes.

## TBT viewer recovery, 2026-12-28 UTC

The volatile TBT build at `9801d86` (guest `a87f317152db`, configuration `45053ceaa27b`) kept streaming when an auxiliary viewer exited abruptly. The browser showed frame 4,004 before reload and 4,106 after rejoining, both at 35 FPS with zero skips. The physical panel was unobserved.

The stock stream boot image `2b60df334a79` stopped advancing in the simulated two-viewer test. After the main viewer closed, there was one further tic and two TFT completions, with no more through 100 million CPU clocks. The single-viewer control continued for 35 tics and 36 TFT completions. The [TBT viewer check](../../tests/firmware/check_tbt_viewer.py) on guest `5de0bc74f1da` at `639b0d4` also saw 35 tics and 36 completions with the auxiliary viewer present. See [Home and relaunch](nuttx.md#tbt-home-and-relaunch) for the integrated test.

## TFT cable recovery on the board, 2026-12-28 UTC

The [seed 6 TFT build](#registered-interrupt-and-fetch-buffer) ran in FPGA SRAM with configuration `45053ceaa27b` and guest `75bb84f4c37f`. The UART loader at `fbf9331` uploaded and verified 4,906,432 bytes in 115.59 s. Receipt `973b3f5d7964` records the panel check. Flash stayed unchanged. This test covered the TFT only and did not exercise power-on boot.

The operator confirmed matching pictures and controls before disconnect. When testing BTN2 and BTN3 with Ethernet unplugged, the operator reported that “the shield keeps moving and turns”. Local play continued through both outages. The viewer recovered twice without a reset. It showed zero skips at frame 2,606 before the first pull.

| Cable pull | Mac link down | Last frame / skips | Recovered frame / skips | Viewer FPS |
| --- | ---: | ---: | ---: | ---: |
| 1 | ~29 s | 7,054 / 11 | 7,487 / 7 | 35.0 |
| 2 | ~34 s | 8,076 / 7 | 8,252 / 0 | 35.0 |

The Mac sampled link state once per second and negotiated 100 Mb/s full duplex each time. The browser retained its last counters during each outage. Recovered values are samples after playback resumed. Skips restart with each connection and exclude the outage.

## Network startup failures in RTL simulation

Standalone guest `2b60df334a79` releases partially opened sockets and skips remote input if setup fails. Control flow and diagnostics changed the linked image from `890aa5ac3c99` by −60 bytes. The [test link](../../tests/firmware/nuttx_doom-offline.c) adds fault injection to the same objects. With either socket, either bind, listen or Ethernet registration forced to fail, each boot displayed five game pictures at the TFT pins. The first matched native E1M1. No socket remained open from the failed setup.

On the normal path, all 116 complete mirror pictures agreed across TFT and Ethernet, including reconnect. The number captured during disconnect depends on when the guest closes the session. The changed executable also shifts instruction placement. A menu tap changed picture 2 after 2,455,133 CPU clocks (37.77 ms). The short simulated DEMO1 comparison matched all 256 native digests in each run and all 255 transmitted pictures and palettes after warm-up.

## Transmit stalls in RTL simulation

With guest `890aa5ac3c99`, the [stalled-link test](../../tests/firmware/check_stream_stall.py) stopped MII TX after ten packets. RX continued to deliver controls. Two distinct pictures completed at the TFT pins during the pause. Picture 5 resumed on Ethernet and matched the TFT without reconnecting.

At 10 Mb/s the TFT and Ethernet each averaged 17.36 FPS over five intervals after attachment. The menu tap changed picture 2 after 112.10 ms on the wire. Run `check-nuttx-doom-stream-slow-rtl` to compare six pictures with and without the tap.

## Local play without a viewer

The [cold boot test](../../tests/firmware/check_stream_boot.py) reproduced the fault in RTL simulation with guest `2b0a971d74bc`. Six calls to the input service left the TFT on its startup bars. Guest `890aa5ac3c99` adds 132 bytes to process the handshake during play and defer template writes until an idle frame. The slot now contains 1,226,670 words including its header.

**Arty TFT, 2026-12-28 UTC.** Three full reads matched the previous installation. After writing game slot `6b3e3d3fba90` and then FPGA configuration `f5cb1d8b453d`, each 16 MiB readback matched the expected bytes. The recovery shell was unchanged. With both viewers paused, JPROGRAM loaded the FPGA from flash. UART reached Doom status bar initialization in 18.30 s without a host upload. NuttShell reported the Doom task at 97.6% CPU before the client joined and again after it left.

All six menu transitions matched within 94 complete pictures, with no skips and a median input-to-decoded-picture latency of 32.10 ms. A second connection received 1,051 pictures at 35.00 FPS with no skips. The browser then displayed E1M1. Ethernet stayed connected. This test did not include a physical power cycle or visual confirmation of the shield.

**RTL simulation.** Both panel builds booted the new slot and completed five game frames with no viewer. The first matched native E1M1 at the display pins, subsequent pictures changed, and neither sent video. A separate TFT run held both MII clocks low throughout boot. It produced the same five game frames. SW2 still selected the shell and SW3 bypassed flash. The [graphics proof](../../tests/rtl/arty_graphics/formal/graphics_properties.svh) checked the latched destination through capture, stalls and reset.

A late viewer, menu tap, disconnect and split handshake exercised both outputs. All 117 mirrored pictures per panel agreed with the Ethernet indices and palette. Local draws continued between sessions. The menu first changed picture 2 after 2,465,257 clocks (37.93 ms). Over 45 steady tics input service used 1.420% of CPU time at one packet per picture and 0.647% at one per three pictures.

The [unpaced test link](../../tests/firmware/nuttx_doom-demo1.c) explicitly turns off both readers in its control run after one warm-up picture. This keeps local LCD traffic out of the Ethernet cost comparison. With the revised display service, guest `e4ee98903ea5` matched all 256 native digests in both short RTL replays. Across 255 intervals the control took 238,258,034 clocks and retired 87,230,207 instructions. Streaming took 238,265,096 clocks and retired 87,233,760 instructions. Neither missed a deadline. The new link and header setup changed instruction placement and counts, so compare the two runs here with each other.

## LCD and Ethernet on the board, 2026-12-27 UTC

Configuration `10e5187f0d01` added the LCD mirror with the same boot ROM and game slot as the Ethernet-only run below. Loaded into FPGA SRAM, it delivered **1,051 complete pictures at 35.00 FPS** to the Mac with no sequence gaps. The Mac detected all six automap changes in 93 consecutive pictures, with a median of 43.30 ms from tap to decode. Chrome also reported 35.0 FPS on the live connection. Sequence numbers count transmitted pictures and exclude draws skipped before capture.

Full-chip readback matched the expected 16 MiB before and after replacing only the FPGA configuration. On JPROGRAM the ROM reported `FLASH OK` at 17.79 s and Doom initialized its status bar at 18.14 s. The standalone run delivered **1,051 pictures at 35.00 FPS** with zero gaps. The same six map transitions took a median of 43.96 ms. One Space tap in Chrome produced a muzzle flash and reduced ammo from 50 to 49. Physical panel visibility and a power cycle were not verified for this image.

## Ethernet alone on the board, 2026-12-27 UTC

The Arty used configuration `557ba2e1ac79`, boot ROM `af4df3d16c5a` and game slot `087e67d7af97` at `0x00400000`. The slot contains NuttX 13.1.1, Doom and the IWAD (guest `2b0a971d74bc`). The Mac was the direct 100 Mb/s full-duplex peer.

With the configuration in FPGA SRAM and the guest in flash, [the native client](../../src/doom-stream/README.md) received 1,051 complete E1M1 pictures at **35.00 FPS**, with no missing sequence numbers. A separate 176-picture run averaged 35.00 FPS with no gaps. Forward and horizontal mouse input changed the view. Firing changed the ammo counter.

The Mac toggled each overlay six times and matched its returned pixel indices against samples from simulation. Median time from sending input to decoding the changed picture was **31.25 ms for automap** and **28.73 ms for the menu**. Both tests received 93 consecutive pictures. These small samples exclude physical input, browser rendering and monitor latency.

Two 16 MiB reads agreed with the previous installation. Full-chip readback after each write confirmed that only the game slot and FPGA image changed. The separate network shell slot remained intact. With all switches off, JPROGRAM reloaded the FPGA from flash. UART reported `FLASH OK` after 17.87 s and Doom status bar initialization after 18.21 s without a host upload. This was a configuration reload with power applied. Physical power cycling and SW3 on this board image remain untested.

After that reload, the same benchmark received **1,051 complete pictures at 35.00 FPS**, with zero skipped sequence numbers. All six automap transitions matched again (31.19 ms median). The [HTML viewer](../../src/doom-stream/README.md#browser-viewer) reconnected in Chrome, displayed E1M1 and opened and closed the menu with M. The browser rate is the arrival rate of complete pictures.

## Video cost in cached RTL simulation

On the mirrored design the unpaced test guest (`9f7fb70117fd`) waits for the initial black LCD frame, then disables mirroring to isolate Ethernet throughput. In `check-nuttx-doom-stream-demo1-short-rtl` both runs matched all 256 native digests. The active run sent 255 complete pictures and palettes (13,005 datagrams) before the last fence stopped simulation. Across 255 intervals it took 2,720 more CPU clocks and retired 1,794 more instructions. Neither run had a late frame. This startup and CONFIG change affects only the test guest.

The full [benchmark](../../firmware/nuttx/README.md#ethernet-game) uses `check-nuttx-doom-stream-demo1-rtl`. Each pair shares a binary, simulator and ROM. Both runs send the opening frame and stage palettes. A debounced test input then detaches the viewer in the control run. The test measures between consecutive TP1 fences. There is no client input during DEMO1.

| Viewer | CPU clocks | Retired | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Detached, `9f7fb70117fd` | 5,589,810,744 | 2,127,630,609 | 58.43 | 17.114 | 25.252 | 28.166 | 33.665 (4054) | 44 |
| Streaming, `9f7fb70117fd` | 5,589,823,900 | 2,127,664,737 | 58.43 | 17.114 | 25.264 | 28.154 | 33.666 (4054) | 44 |
| Earlier detached, `fc1bee7532ee` | 5,589,568,949 | 2,127,622,445 | 58.43 | 17.113 | 25.249 | 28.167 | 33.673 (4054) | 44 |
| Earlier streaming, `fc1bee7532ee` | 5,589,597,223 | 2,127,660,593 | 58.43 | 17.113 | 25.240 | 28.168 | 33.674 (4054) | 44 |

With `9f7fb70117fd`, streaming added 13,156 clocks and 34,128 retired instructions over 5,025 intervals, or **+2.62 clocks and +6.79 instructions per frame** (+0.00024% elapsed time). The same 44 frames missed the 35 Hz budget. Both runs sampled every complete 100 Hz input period. The longest gap between reads was 10.97 ms detached and 11.11 ms streaming.

Before the LCD mirror, streaming added 5.63 clocks and 7.59 instructions per frame on `fc1bee7532ee`. Compare within each pair. Test startup, code layout, timer phase and cache effects can change these small differences.

All 5,026 frame digests matched in both runs. The [wire checker](../../tests/firmware/stream_wire.py) verified all 256,326 transmitted UDP datagrams, frame digests and palettes at the MII pins. The [browser decoder](../../src/doom-stream/README.md#browser-viewer) reproduced the same 5,026 indexed frames and palettes from that recording.

The initial polling implementation (`c2ffa69840e7`) combined NuttX, Telnet and the game before adding video. All 5,026 digests matched. It took 5,565,267,440 clocks and retired 2,126,934,419 instructions, averaging 58.69 FPS with 39 late frames. The [earlier headless guest](nuttx.md#headless-demo1-throughput) averaged 59.04 FPS with 32 late. The links differ, so their difference includes layout effects.

## Interactive test in cached RTL simulation

On the mirrored design four live runs sent 6, 15, 48 and 48 pictures. The checker decoded the LCD pins and compared each RGB565 digest with a downscaled reconstruction from the Ethernet indices and palette. All 117 matched, including the menu change and reconnect. At 32.5 MHz SPI, the median interval from the last MII packet to the end of the corresponding LCD transfer was **17.10 ms**. This measures wire completion. Panel refresh and browser repaint add their own delay.

`check-nuttx-flash-stream` verified SW3 recovery without a flash read, SW2 shell override and a 1,226,633-word cold boot to the session listener. `check-nuttx-doom-stream-live-rtl` ran the standalone guest (`2b0a971d74bc`) with and without a menu tap. The first changed picture finished transmission 2,459,311 clocks (37.84 ms) after input injection. This is one MII-to-MII sample. It excludes the Mac, cable and display. ICMP interleaved with video. A second client completed a split TCP handshake after disconnect and received a full picture under a new session ID.

Each picture occupies 68,592 bytes including Ethernet framing and minimum packet gaps, or 19.21 Mb/s at 35 FPS.

The [input test](../../tests/firmware/check_stream.py) compared two rates of neutral input on the same guest. All 48 E1M1 images agreed. It measured 45 steady tics between calls to `remote_command`. The tally includes the receive trap through resume, the time between calls to `sched_yield` bracketing the network worker and the interval from `remote_command` to `TryRunTics`. Overlaps count once. The worker window includes scheduling time and can include unrelated work. These fractions describe input service in this scene.

| Input schedule | Packets | Service clocks | Total clocks | Time in service |
|---|---:|---:|---:|---:|
| Every third picture | 15 | 543,088 | 83,571,468 | 0.650% |
| Every picture | 45 | 1,187,258 | 83,571,380 | 1.421% |

## Parallel TFT

**RTL simulation.** With guest `2b0a971d74bc` and the revised writer, `check-nuttx-doom-stream-live-tft-rtl` compared RGB565 digests decoded at the 8080 pins with images reconstructed from the MII packets. All four startup patterns and all 117 pictures matched. The first changed picture after a menu tap was frame 2 at 2,459,311 CPU clocks (37.84 ms from input to MII completion). Median time from the final packet to TFT chip-select release rose from 19.66 to 19.68 ms. Neither measure includes panel refresh.

`check-nuttx-flash-stream-tft` passed SW3 rescue, SW2 shell selection and a cold boot from the 1,226,633-word stream slot. The guest reached the session listener after 411,665,355 simulated CPU clocks (6.33 s). The TFT had completed its startup image.

The [pin test](../../tests/rtl/tft_scanout/tft_scanout_test.cpp) measured 1,637,023 clocks per game window (25.18 ms at 65 MHz) with [slower control writes](../architecture/arty-a7-soc.md#indexed-ethernet-video). The eleven address and write bytes plus the first pixel byte cost 1,116 extra clocks over the original 1,635,907. Reserving alternate memory cycles for Ethernet gave the same count. The test also stalls both read stages and checks reset during command and pixel writes. See the [shield procedure](../../firmware/nuttx/README.md#parallel-tft-shield).

**Arty hardware.** The operator confirmed that Doom was visible and looked correct on the Hosyond shield with configuration `ed5110afc756` (seed 4) in FPGA SRAM. The Ethernet viewer advanced from frame 907 to 1,082 at 35.0 FPS with zero reported skips. That counter measures the stream. Panel refresh was not measured.

The first configuration (`5ba9032fe7c1` at `39b3af5`) streamed successfully but left the shield white. A standalone diagnostic (`536781aba3b9`) showed six clean bands at 500 ns per phase and four more with 30 ns pixel phases. The working game build keeps the original reset delays and pixel rate, extending only control writes and the first pixel byte.

**Flash installation.** Two backups and a third 16 MiB read matched the prior Pico installation. The programmer verified the 3,825,788-byte TFT configuration at offset zero. Full-chip readback confirmed that all subsequent bytes were unchanged, including game guest `2b0a971d74bc` and the separate network shell.

After a power cycle with JP1 fitted, the shield displayed Doom and the viewer reconnected without a host upload. The stream advanced from frame 958 to 1,092 at 35.0 FPS with zero reported skips. The operator saw cyan small ammo counts on the shield where the viewer showed yellow. The large red HUD digits and blue floor agreed.

**Gamma comparison.** Diagnostic `536781aba3b9` drew the same 15 grays and 15 colors at 500 ns and 30 ns per pixel bus phase. Both showed a reversal in the gray ramp and cyan in place of the pale yellow ammo color (`0xffee`). Adding only the [two gamma tables](../architecture/arty-a7-soc.md#indexed-ethernet-video) restored pale yellow and warm face tones at both speeds. This was a visual comparison. The pin test checks all 32 control bytes, interrupts a curve with reset and verifies both curves replay. At 65 MHz the added startup cost is 3,168 clocks (48.74 µs). Game windows still take 1,637,023 clocks.

The operator confirmed the corrected ammo, face and wall colors in the running game with configuration `5ac16c6e4b3b` in SRAM. Three complete reads matched the previous installation before programming. The programmer verified the configuration and full-chip readback matched it byte for byte. All 12,951,428 bytes after the configuration were unchanged.

With Ethernet disconnected, the first reset left DONE low and the initial power check showed a white panel. A second JTAG reset without a host bitstream booted the installed image. UART reported `FLASH OK`, NuttShell, WAD loading and Doom status bar initialization. The operator confirmed the startup bars then and again after removing all power and reconnecting USB alone. DONE and EOS were high with no CRC error after the cold boot. The first failure remains unexplained. That guest (`2b0a971d74bc`) waited for a viewer before replacing the bars.

## FPGA timing

### Registered interrupt and fetch buffer

At `dc2c2a7`, Pico passed the [routing criteria](#six-reset-copies-and-router-settings) with 3/8 overall and 2/5 on seeds 4–8. **TFT missed the repeatability target** with 2/8 and 1/5. We kept the same clocks, constraints and ripup settings for all 16 trials.

Both builds use seed 6. It cleared the 66.3 MHz margin on both panels and reproduced both route reports byte for byte during packaging. The Pico configuration `2cffa892b80e` reached 68.41 MHz and the TFT configuration `45053ceaa27b` reached 66.55 MHz in routing. Both passed the DDR, graphics, MII, crossing and bitstream checks. The CPU still runs at 65 MHz. The [TFT cable test](#tft-cable-recovery-on-the-board-2026-12-28-utc) used this configuration. The Pico seed 6 build has not run on the board.

The frequency comparison uses `63c8301` as the baseline.

| Panel | Passes before → after | Mean CPU MHz before → after | Change (MHz) | Standard error (MHz) |
| --- | --- | --- | ---: | ---: |
| Pico | 3 → 3 | 65.04 → 64.81 | −0.23 | 0.97 |
| TFT | 2 → 2 | 63.61 → 63.78 | +0.17 | 0.79 |

The changes are smaller than the standard error of the two means' difference, treating the builds as independent samples. Even with the buffer disabled, equivalent logic mapped to 41 fewer LUTs on Pico and 60 fewer on TFT. We cannot attribute a frequency change to either edit. Seven of eight Pico critical CPU paths ran through decode. Six of eight TFT paths started at the writeback class or operation.

| Panel | IRQ only (`b984eba`) | With buffer | LUTs before → after | Flip-flops before → after |
| --- | --- | --- | ---: | ---: |
| Pico | `d39d8f12365a` | `57c080b33018` | 14,712 → 14,796 | 9,186 → 9,285 |
| TFT | `f337ca85f2a2` | `51e50c92fdc3` | 14,674 → 14,720 | 9,192 → 9,291 |

These are synthesis counts for the named netlists. Block RAM and DSP counts stayed fixed. With guest `e4ee98903ea5`, both 255-interval RTL simulations matched the IRQ-only build byte for byte in the frame profiles, event logs and MII captures.

Routed MHz for the buffered build. A star marks a miss.

| Panel | Seed | CPU | DDR | Graphics | MII RX | MII TX |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Pico | 1 | 62.49* | 101.91 | 41.03 | 164.91 | 97.76 |
| Pico | 2 | 67.11 | 86.63 | 41.99 | 129.45 | 93.67 |
| Pico | 3 | 63.82* | 97.66 | 40.80 | 175.07 | 101.75 |
| Pico | 4 | 63.65* | 100.14 | 40.40 | 149.88 | 90.74 |
| Pico | 5 | 62.38* | 94.07 | 37.38 | 168.46 | 91.37 |
| Pico | 6 | 68.41 | 97.67 | 38.20 | 155.28 | 100.96 |
| Pico | 7 | 67.38 | 88.58 | 41.20 | 170.01 | 92.14 |
| Pico | 8 | 63.25* | 97.19 | 40.08 | 153.92 | 102.13 |
| TFT | 1 | 65.84 | 92.17 | 41.67 | 178.19 | 94.52 |
| TFT | 2 | 63.63* | 89.52 | 40.09 | 132.00 | 95.11 |
| TFT | 3 | 64.09* | 95.04 | 37.32 | 165.65 | 83.56 |
| TFT | 4 | 62.24* | 96.53 | 40.38 | 179.15 | 98.04 |
| TFT | 5 | 62.94* | 82.88* | 42.06 | 171.79 | 88.19 |
| TFT | 6 | 66.55 | 89.43 | 41.12 | 172.38 | 94.46 |
| TFT | 7 | 62.97* | 94.78 | 40.03 | 169.15 | 101.84 |
| TFT | 8 | 62.02* | 97.09 | 38.99 | 148.77 | 99.75 |

### Six reset copies and router settings

At `63c8301` we split the performance reset, simplified the palette and UART counters and selected the fall-through PC earlier. We held the Pico (`4a421276f726`) and TFT (`a23c68e2ab09`) netlists and constraints fixed. The table gives routed MHz. A star marks a miss. No image was packaged.

The first three seeds on both panels ranked four nextpnr settings by mean CPU frequency. We included misses and scored a 20-minute timeout as zero.

| Setting | Heap weight / exponent | Alternate weights | Timing ripup | Pico CPU 1–3 | TFT CPU 1–3 | Mean MHz |
|---|---|---|---|---|---|---:|
| previous | 40 / 4 | yes | no | timeout, 59.18*, 66.23 | 54.13*, 56.05*, 60.82* | 49.40 |
| stock | 10 / 2 | no | no | 59.40*, 60.32*, 59.18* | 63.81*, 56.44*, 62.72* | 60.31 |
| medium | 20 / 3 | yes | no | 60.13*, 62.46*, 64.98* | 60.85*, 58.65*, 54.29* | 60.23 |
| ripup | 30 / 4 | yes | yes | 64.41*, 64.57*, 63.57* | 66.16, 64.18*, 63.03* | 64.32 |

The five completed runs at the previous setting averaged 59.28 MHz. Stock TFT seed 1 reached 82.23 MHz on DDR. All three DDR misses in the study also missed CPU timing.

We selected ripup before running seeds 4–8. Each panel needed three passes overall, two on the five fresh seeds and one fresh pass at or above 66.3 MHz on the CPU. A pass requires all five clocks and the crossing checks. Pico cleared all three criteria with 3/8 overall, 3/5 fresh and a peak of 67.77 MHz. TFT fell short with 2/8, 1/5 and 65.43 MHz on its one fresh pass.

| Panel at ripup | Seed | CPU | DDR | Graphics | MII RX | MII TX |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Pico | 1 | 64.41* | 92.35 | 39.73 | 149.34 | 96.96 |
| Pico | 2 | 64.57* | 99.45 | 40.71 | 166.50 | 87.67 |
| Pico | 3 | 63.57* | 92.79 | 42.06 | 158.18 | 100.42 |
| Pico | 4 | 65.39 | 100.72 | 41.12 | 156.76 | 95.72 |
| Pico | 5 | 64.44* | 83.02* | 41.11 | 154.11 | 99.81 |
| Pico | 6 | 64.54* | 95.57 | 42.46 | 168.10 | 99.86 |
| Pico | 7 | 67.77 | 99.18 | 40.85 | 178.19 | 83.67 |
| Pico | 8 | 65.62 | 90.66 | 38.67 | 176.65 | 101.17 |
| TFT | 1 | 66.16 | 97.93 | 36.85 | 181.92 | 91.42 |
| TFT | 2 | 64.18* | 97.51 | 39.30 | 172.92 | 89.56 |
| TFT | 3 | 63.03* | 96.61 | 43.44 | 166.09 | 97.34 |
| TFT | 4 | 62.85* | 88.01 | 40.02 | 164.18 | 84.14 |
| TFT | 5 | 65.43 | 95.16 | 42.00 | 185.70 | 106.84 |
| TFT | 6 | 62.44* | 96.81 | 38.95 | 168.69 | 97.93 |
| TFT | 7 | 62.99* | 93.08 | 40.47 | 161.16 | 100.42 |
| TFT | 8 | 61.81* | 82.78* | 39.38 | 147.45 | 96.14 |

### Registered fall-through and five reset copies

At `9059dbc` the first three placements passed twice on Pico and once on TFT. The two slowest CPU paths ran from address decode to the palette RAM on Pico and from the shared local reset into request acceptance on TFT. We stopped this trial after seed 3 to address both paths. Values are routed MHz. A star marks a miss. These trials produced timing reports only.

| Netlist | Panel | Seed | CPU | DDR | Graphics | MII RX | MII TX |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `189fb0ffea42` | Pico | 1 | 69.26 | 94.77 | 42.86 | 170.01 | 91.75 |
| | | 2 | 69.09 | 103.87 | 42.23 | 166.56 | 86.15 |
| | | 3 | 57.33* | 95.46 | 40.39 | 172.56 | 91.23 |
| `97f6b13e5723` | TFT | 1 | 63.79* | 97.19 | 35.32 | 144.01 | 81.66 |
| | | 2 | 65.63 | 97.00 | 38.83 | 154.51 | 100.82 |
| | | 3 | 53.01* | 91.99 | 41.04 | 157.51 | 102.20 |

### Independent display write enables

The bridge at source SHA-256 `db26793f0f3f` decodes CONFIG, PALETTE and PRESENT in parallel. A Yosys comparison against `c692b56` found identical outputs, child ports and register inputs for all eight combinations of panel type and TP1 enable. The earlier display path was no longer the longest path in these six routes. All three Pico attempts missed 65 MHz, so this revision was dropped from the timing study. Neither image was packaged.

| Netlist | Panel | Seed | CPU | DDR | Graphics | MII RX | MII TX |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `a0d2c85833bc` | Pico | 1 | 60.44* | 88.94 | 40.62 | 150.83 | 101.98 |
| | | 2 | 61.27* | 96.07 | 43.47 | 145.69 | 92.06 |
| | | 3 | 62.52* | 94.13 | 44.92 | 137.61 | 95.92 |
| `78c94490f09e` | TFT | 1 | 60.55* | 92.41 | 39.10 | 154.58 | 89.18 |
| | | 2 | 67.87 | 91.68 | 39.41 | 156.96 | 94.61 |
| | | 3 | 64.14* | 97.33 | 37.05 | 140.63 | 82.82 |

Values are routed MHz. A star marks a missed target. Both seed 1 runs were repeated after a file output error. All ten reported rates matched.

### Earlier placements

The [stream target](../../CMakeLists.txt) uses 120 RAMB36 and 20 RAMB18 blocks, equivalent to 130 of 135 full blocks. All rows use the same constraints. Values are routed MHz. A star marks a clock that missed its target. Both MII clocks passed 25 MHz on every route.

| Netlist | Change | Seed | CPU | DDR | Graphics | MII RX | MII TX |
|---|---|---:|---:|---:|---:|---:|---:|
| `a1ce2c705121` | Initial | 1 | 60.86* | 88.82 | 40.28 | 154.70 | 97.18 |
| | | 2 | 56.62* | 97.71 | 37.83 | 158.68 | 97.93 |
| | | 3 | 61.81* | 89.44 | 37.94 | 156.37 | 87.99 |
| | | 4 | 61.87* | 92.76 | 40.45 | 153.42 | 98.51 |
| | | 5 | 60.86* | 90.33 | 37.48 | 147.78 | 96.43 |
| | | 6 | 58.03* | 87.34 | 35.51 | 156.27 | 86.93 |
| `995ac138f3b5` | Registered reset | 1 | 62.07* | 91.04 | 43.22 | 171.53 | 97.64 |
| | | 2 | 66.53 | 95.31 | 38.60 | 184.50 | 106.03 |
| `144cbaed0303` | Formatted sources | 2 | 66.53 | 95.31 | 38.60 | 184.50 | 106.03 |
| | | 3 | 63.78* | 101.72 | 41.56 | 172.41 | 100.64 |
| `4e6b7a026551` | UDP zero checksum and MAC completion fix | 1 | 62.96* | 86.50 | 41.94 | 190.77 | 95.25 |
| | | 2 | 65.41 | 90.85 | 42.69 | 159.87 | 81.18 |
| | | 3 | **66.19** | 93.14 | 38.50 | 175.87 | 94.23 |
| `d27985eba630` | LCD mirror | 1 | 61.38* | 91.32 | 40.97 | 168.72 | 103.26 |
| | | 2 | 58.59* | 91.65 | 39.53 | 145.24 | 89.64 |
| | | 3 | **67.33** | 91.43 | 44.74 | 170.18 | 96.19 |
| `214ed5433d76` | First parallel mirror | 3 | 59.24* | 85.58 | 35.59 | 150.58 | 98.98 |
| `60bfc31d4113` | Parallel mirror | 1 | 61.50* | 98.92 | 40.09 | 149.48 | 91.87 |
|  |  | 2 | 61.05* | 97.10 | 41.36 | 147.73 | 99.65 |
|  |  | 3 | 64.09* | 98.39 | 38.70 | 154.87 | 99.04 |
|  |  | 4 | **68.32** | 93.30 | 39.93 | 161.58 | 95.32 |
|  |  | 5 | 62.73* | 92.06 | 40.39 | 164.77 | 101.68 |
|  |  | 6 | 61.93* | 84.98 | 36.15 | 153.66 | 105.91 |
| `520d6621fe3d` | Pico after TFT selection | 1 | 59.76* | 96.16 | 40.60 | 157.46 | 93.54 |
|  |  | 2 | **67.32** | 95.68 | 42.56 | 173.61 | 97.83 |
|  |  | 3 | 60.71* | 98.52 | 37.73 | 165.89 | 93.08 |
|  |  | 4 | 64.24* | 94.80 | 40.93 | 172.12 | 104.79 |
| `e5d97b086517` | TFT with slower control writes | 1 | 62.33* | 96.96 | 42.44 | 167.28 | 100.31 |
|  |  | 2 | 61.14* | 85.95 | 42.70 | 156.32 | 96.68 |
|  |  | 3 | 58.76* | 86.82 | 38.96 | 182.45 | 98.55 |
|  |  | 4 | **65.88** | 95.17 | 41.93 | 153.59 | 101.37 |
|  |  | 5 | 62.18* | 82.03* | 43.01 | 168.72 | 101.85 |
| `ccc7feae5117` | TFT with HSD gamma | 1 | 61.87* | 89.51 | 39.91 | 145.31 | 98.94 |
|  |  | 2 | **69.18** | 98.89 | 45.25 | 164.10 | 97.97 |
|  |  | 4 | 62.31* | 97.55 | 43.37 | 150.06 | 102.27 |
| `8f2837eeab39` | TFT with local play | 1 | 64.32* | 102.59 | 39.71 | 143.47 | 100.05 |
|  |  | 2 | 63.13* | 99.08 | 36.88 | 171.61 | 100.81 |
|  | TFT placement timed out | 3 | — | — | — | — | — |
|  |  | 4 | 62.57* | 89.61 | 41.27 | 158.48 | 105.11 |
|  |  | 5 | 64.51* | 102.85 | 39.56 | 182.25 | 98.43 |
|  |  | 6 | 64.05* | 97.70 | 40.55 | 173.16 | 94.52 |
|  |  | 7 | 64.97* | 98.59 | 43.30 | 175.78 | 107.26 |
|  |  | 8 | 62.80* | 84.93 | 42.15 | 141.32 | 86.98 |
|  |  | 9 | 59.60* | 93.26 | 40.69 | 181.06 | 99.56 |
|  |  | 10 | 59.78* | 81.73* | 41.31 | 145.69 | 102.90 |
|  |  | 11 | 63.58* | 89.63 | 36.58 | 162.73 | 85.64 |
|  |  | 12 | **65.06** | 102.04 | 39.85 | 187.55 | 101.27 |
|  |  | 13 | 60.20* | 91.48 | 41.52 | 163.32 | 104.23 |
|  |  | 14 | 60.86* | 94.09 | 36.99 | 144.34 | 96.66 |
| `7d2485f60c06` | Pico with local play | 1 | 62.77* | 91.36 | 40.68 | 145.37 | 89.32 |
|  |  | 2 | 57.28* | 91.07 | 38.81 | 133.49 | 93.77 |
|  |  | 3 | 55.57* | 89.81 | 39.54 | 145.16 | 93.16 |
|  |  | 4 | 63.58* | 99.30 | 40.17 | 154.56 | 92.52 |
|  |  | 5 | 56.32* | 89.14 | 40.70 | 153.30 | 96.87 |
|  |  | 6 | 62.03* | 101.47 | 39.82 | 152.53 | 80.80 |
|  |  | 7 | **67.08** | 96.52 | 40.54 | 168.63 | 99.10 |
|  |  | 8 | **65.93** | 91.92 | 43.59 | 165.54 | 103.23 |

Seed 3 produced bitstreams `d13d8d0f2503` for Ethernet alone and `ba9dd51ee500` with the mirror. Both passed routed clock crossings and decoded to 9,012 source frames plus 436 zero-filled frames. Mirroring added no block RAM.

After adding panel selection, the original Pico seed missed timing on a fresh synthesis. Pico seed 2 (`1f1ee6006f66`) and parallel seed 4 (`149d8d5e0797`) passed clock crossings and the same frame checks. Both use boot ROM `af4df3d16c5a` and the same block RAM count. Repeating the parallel route produced identical FPGA configuration instructions.

With slower TFT control writes, seed 4 alone met every clock target. Its bitstream (`7308ddc02a11`) passed the same crossing and frame checks with unchanged boot ROM and block RAM count.

With the HSD gamma tables, seed 2 (`22becfabfe15`) passed all clock, crossing, DDR pin and frame checks. Repeating the route produced identical FPGA configuration bytes. The boot ROM and block RAM count stayed the same.

With local play, TFT seed 12 was the sole passing shield route. Its CPU margin was 0.06 MHz. Seed 3 stopped after ten minutes in placement and produced no timing report. Pico seeds 7 and 8 passed. Seed 7 had more CPU margin. Both selected configurations (TFT `f5cb1d8b453d`, Pico `4f9b57f8eb2f`) reproduced byte for byte through the standard build and passed all crossing, DDR pin and 9,448 configuration frame checks. Both retained boot ROM `af4df3d16c5a` and the same block RAM count.

Netlists from `4e6b7a026551` onward implement the corrected checksum. Earlier runs emitted `0000` on frame 641 part 16 and frame 829 part 0. Both now carry `ffff` and pass independent UDP validation. [The RTL regression](../../tests/rtl/indexed_scanout/indexed_scanout_test.cpp) forces that case directly.

## Portable memory maps

Local Yosys synthesis of the shared RAM revision (SHA-256 prefixes `e7d7d42b3fa5` for [RAM](../../rtl/memory/dual_clock_ram.v), `9f6c8b7e5de6` for the [MAC](../../rtl/peripherals/ethernet/mii_mac.v)). The generic estimate excludes declared macros and counts the 256-byte stream UART receive queue as logic. ECP5 mapping uses the actual arrays and boot ROM.

| Profile | Macro bits | Generic logic cells | Arrays over 4,096 bits mapped to RAM | ECP5 RAM blocks | LUT4 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `boot` | 3,591,616 | 63,013 | 43 | 235 | 11,146 |
| `lcd-boot` | 4,124,096 | 64,909 | 44 | 269 | 11,645 |
| `console-flash-stream` | 4,255,168 | 76,940 | 47 | 278 | 12,982 |
| `console-flash-stream-tft` | 4,255,168 | 76,993 | 47 | 278 | 12,746 |

All four exceed the ECP5-85’s 208 blocks. These checks establish memory inference only. No ECP5 placement, timing or hardware result is claimed. Reproduce with the [port checks](../architecture/portability.md#bring-up-a-port).
