# Arty A7-100T board results

The board measurements below belong to the image and guest versions listed in each entry. See the [TP1 software comparison](arty-demo1-software.md) for the renderer changes and the [frame-time comparison](arty-frame-time.md) for earlier design choices and measurements.

## NuttX Ethernet game

See the [indexed video results](arty-stream.md) for routed timing, board playback, input response and the simulated CPU cost of streaming.

## Display shield storage

The first `arty-a7-100t-storage-tft` build on top of `c88d8a2` used the same 65 MHz CPU, 83⅓ MHz memory and 25 MHz display and Ethernet targets. The synthesized netlist SHA-256 starts with `4ecedf342d0dd194`. All six placements used the same clocks and timing rip-up. Frequencies are routed estimates in MHz.

| Seed | CPU | Memory | Graphics | MII RX | MII TX | Outcome |
|---:|---:|---:|---:|---:|---:|---|
| 1 | 63.82 | 96.16 | 39.88 | 154.63 | 102.54 | CPU missed |
| 2 | 64.93 | 92.85 | 39.53 | 162.89 | 108.42 | CPU missed |
| 4 | 62.54 | 88.79 | 40.37 | 154.23 | 104.76 | CPU missed |
| 6 | 62.27 | 79.55 | 42.15 | 158.83 | 91.75 | CPU and memory missed |
| 7 | 65.08 | 88.07 | 42.50 | 161.34 | 107.49 | Passed |
| 12 | 64.23 | 91.09 | 40.86 | 152.09 | 96.95 | CPU missed |

Rebuilding seed 7 reproduced its FASM byte for byte. The DDR checks, nine crossing checks and frame verification passed. The tightest crossing ran from MII RX to CPU at 8.838 ns against a 15.384 ns limit. The CPU margin is very small. These checks do not measure the shield's external data setup or hold time.

The intermediate `67327c9` metered TFT without storage also routed at its registered seed 2. The CPU, memory, graphics, MII RX and MII TX estimates in MHz were 66.10, 88.00, 36.49, 165.70 and 88.87 respectively. This was a route-only check. The subsequent isolation of the optional ports restored the pre-storage metered design's synthesized cell types, parameters, connections and ports.

### Volatile storage trial

On 2026-12-30 the 65 MHz seed 7 image ran with in-progress software based on `67327c9`. This test used a dedicated link-local Ethernet pair and the Python standard FTP client. The following SHA-256 values identify the two artifacts.

| Artifact | SHA-256 |
|---|---|
| SRAM configuration | `a01ff7b33815fb0ece594de59a9e2f3c88e8da1062f8ace6161d240805246ee7` |
| DDR guest | `f98a80cadee7c872d33577f4dfbf6bf91807713e6e67fdd7732b653d879bdd4a` |

The first read-only probe reported FAT32, 15,193 MiB capacity and 15,121 MiB free. The 4,196,020-byte shareware upload took 27.93 seconds to send. The client received FTP 226 after about 49.8 seconds including the save and readback. All 18 original root names remained and `DOOMOS` appeared. The final probe reported 15,116 MiB free. Existing file contents were not compared.

Shell commands launched the card, built-in and card copies in order. Each run reported 276 frames and returned to Home. These are serial observations. This trial predates the revised login, duplicate check and save timeout. It did not test cold power-up, confirm the physical panel or write flash.

### Storage at 66.600 MHz

The full storage TFT design met timing at exactly 66.600 MHz on 2026-12-30. These trials used the [dedicated CPU MMCM](#cpu-clock-trials-on-the-metered-tft), the display shield SD controller, XADC and Ethernet. The first two routes used the six-input LUT limit on `67327c9`. The remaining three used normal wide LUT mapping on `304aad9`. All kept the DDR, graphics and Ethernet clocks, timing weight 30, criticality exponent 4, alternate router weights and timing rip-up. Values are routed estimates in MHz.

| Mapping | Netlist SHA-256 prefix | Seed | CPU | Memory | Graphics | MII RX | MII TX | CPU slack (ns) |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| LUT6 | `050cb2441680` | 6 | 59.730 | 91.709 | 41.696 | 153.280 | 109.625 | −1.727 |
| LUT6 | `050cb2441680` | 2 | 55.723 | 102.354 | 41.852 | 136.949 | 79.675 | −2.931 |
| Wide | `bb33c823ab50` | 7 | 64.927 | 99.602 | 39.882 | 154.059 | 105.175 | −0.387 |
| Wide | `bb33c823ab50` | 12 | 64.284 | 92.251 | 42.854 | 135.740 | 87.982 | −0.541 |
| Wide, 850 ps | `63b44e075dbe` | 6 | **66.716** | 86.520 | 49.400 | 152.346 | 101.760 | **+0.026** |

For the passing experiment, `scratchpad -set synth_xilinx.abc9.W 850` before `synth_xilinx -family xc7 -abc9` raised the estimated wire cost used for LUT mapping from 300 to 850 ps. The CPU RTL and timing requirements stayed unchanged. All nine crossings passed. The smallest crossing margin was 8.094 ns from CPU to MII TX. Decoding the packed image reproduced all 9,012 source frames and 436 zero-filled frames. The router estimates 26 ps of CPU slack. This is a timing model estimate. The lab run did not measure the silicon margin. A new placement needs its own checks. The [registered storage build](../../firmware/nuttx/README.md#storage-clock) selects this recipe at 66.600 MHz. The default stays at 65 MHz.

On 2026-12-30 the registration change on top of `38a68da` reproduced seed 6. The mapped netlist `00dd02b78d88` matched all 28,932 cell names, types, parameters and connections. The FASM files differed in 229 routing comments containing generated names. The configuration digest was `dfacfaa49f15`. The packed files differed only in their timestamp. Both had SHA-256 `3934dea833831f8dda11b0de8748b32ce881497111076b3c398a0e745d5f7810` from the sync word onward. Compared with `fda9650`, the default storage and metered builds preserved all 27,788 and 27,784 mapped cells respectively, including their connections.

With the status bar change from `4c000a0` and the viewer queue fix from `38a68da`, the library simulation used 34,936,868 work clocks at 65 MHz and 35,155,222 at 66.600 MHz over 35 tics. The stream and power builds used 35,004,843 and 35,027,355 work clocks at 65 MHz. The regression limit is now 36 million clocks for all three builds, about 2.4% above the slowest result. This tightens the prior allowance of about 10%. All four runs matched the [pinned panel sequence](../../tests/firmware/check_tbt_pace.py) without a viewer. These were simulator runs. The hardware readings below belong to the earlier experiment.

The isolated NuttX build used a 66,600,000 Hz timer and 133 clocks per UART bit. The matching RTL simulation scheduled 999 CPU, 375 graphics and 1,250 memory edges per repeat. It rendered the same 35-frame sequence in 66,599,855 clocks, including pacing. Selecting the card copy through the button pins with Ethernet off produced the expected opening frame, 8,285 sector reads and zero writes. The default build still uses 65 MHz.

The Arty then ran this pair in volatile SRAM and DDR with SW3 selecting recovery. The ROM verified the DDR image before launching. The shell read the existing FAT32 file twice with a built-in launch between them. Each run returned to Home after `doom quit` eight seconds after status bar initialization. The final JTAG status passed. The card was only read during this trial. The serial trace does not establish physical panel visibility or a cold restart.

| SHA-256 | Value |
|---|---|
| FPGA configuration | `dfacfaa49f151e04868430f33aeff97c1030608598d807109fa3c95b4907a6b8` |
| Packed bitstream | `35acd587e12f02ca44fbae04499a3340ab9675bd78c13870f09942fec5316386` |
| NuttX guest | `6f1d822305f57994ab8f6c2744cb1332aafd47aa0ff24503d7608c3a98da5265` |

| Source in order | Draws | Timer ticks | Samples | FPS | Input (mJ/draw) | Core + BRAM (mJ/draw) |
|---|---:|---:|---:|---:|---:|---:|
| Card | 276 | 526,299,519 | 79,024 | 34.926 | 87.889 | 8.518 |
| Built-in | 276 | 526,301,430 | 79,025 | 34.926 | 87.876 | 8.524 |
| Card | 276 | 526,299,463 | 79,024 | 34.926 | 87.867 | 8.526 |

Across 828 draws the [run meter](../../firmware/nuttx/README.md#console-devices) recorded 87.877 mJ per draw at the board input and 8.523 mJ per draw on the combined FPGA core and BRAM rail. The interval covers paced gameplay. It excludes file loading, and the shared rail powers more than the CPU.

### Retail games over FTP

On 2026-12-30 the Arty ran the same 66.600 MHz FPGA configuration as the [storage trial](#storage-at-66600-mhz) with a different guest. The guest at `c32bf9f` had SHA-256 `7b1d3da5847b006b406dec1378938524b2ebd305c16850b550b0e8ff12090094`. SW3 selected UART recovery and the ROM verified the DDR copy. This was a volatile test. The console used the display shield’s existing FAT32 volume with 15,193 MiB capacity and 15,116 MiB initially free.

The [sender](../../tools/arty/send_wad.py) uploaded two local IWADs over the direct Ethernet cable. Each new file passed the [edition check](../../firmware/nuttx/launcher/edition.c) before creation. FTP returned `226 Verified on card` after a fresh mount and byte comparison. Send time runs from opening the client to its final data callback. The next interval ends at the server’s reply. Startup runs from the shell launch request to status bar initialization, including a separate SD read and SHA-256 check.

| Game | File in `/mnt/sd/DOOMOS` | Bytes | Send (s) | Verify and save (s) | Startup (s) |
|---|---|---:|---:|---:|---:|
| The Ultimate DOOM | `DOOM.WAD` | 12,408,292 | 83.25 | 80.88 | 40.59 |
| DOOM II | `DOOM2.WAD` | 14,604,584 | 98.47 | 95.25 | 47.96 |

Both games reported the expected edition and first map. The shell sent `doom quit` eight seconds after status bar initialization. The [meter](../../firmware/nuttx/README.md#console-devices) covers paced gameplay only. The FPGA core and BRAM share a rail.

| Game | Draws | Timer ticks | Samples | FPS | Input (mJ/draw) | Core + BRAM (mJ/draw) |
|---|---:|---:|---:|---:|---:|---:|
| The Ultimate DOOM | 277 | 528,264,156 | 79,319 | 34.922 | 87.894 | 8.569 |
| DOOM II | 277 | 528,266,155 | 79,320 | 34.922 | 88.302 | 8.656 |

Each quit returned to Home and restored browsing. After the second quit, ping succeeded and two new Telnet sessions read `/etc/init.d/rcS`, listed `sd/` from `/mnt`, and confirmed both file sizes and the existing 4,196,020-byte `DOOM1.WAD`. The operator subsequently reported playing DOOM II on the console. The automated run did not verify panel visibility. No cold boot was tested.

### Heretic in the 66.600 MHz storage simulation

At `ed34538` the [two-game test](../../tests/firmware/check_tbt_heretic.py) ran the storage guest with SHA-256 `b7481dfe51ebd622b913ae1e766286eb1fae174ced0b646abaae225d2fe158fb`. It verified Heretic on a simulated FAT32 card, launched E1M1, returned Home, launched built-in DOOM and returned Home again. The simulator counted 21,893 SD reads and zero writes.

The panel completed Heretic frame 17 exactly 31,130,257 CPU clocks after frame 1. That gives **34.23 FPS** over 16 intervals. TP1 processed 252 floor and ceiling spans per draw. All 17 panel hashes matched the sequence checked against the software renderer.

A separate run preloaded the same IWAD and bypassed card loading. The opening went from 12.45 FPS at `836cca4` to 34.49 FPS at `ed34538` over the first 16 render intervals. The longer run averaged 35.05 FPS over 79 intervals. Across that run and a moving camera test, all 129 indexed frame hashes and 126 completed panel hashes matched the native renderer at the corresponding game tics.

The [DOOM pacing test](../../tests/firmware/check_tbt_pace.py) retained the 35-frame panel digest. It measured 66,600,036 clocks for 35 tics, including 34,784,536 work clocks against a 36,000,000-clock budget.

## CPU clock trials on the metered TFT

**The full console met timing at 66.600 MHz.** With six-input LUT mapping and seed 6, the longest CPU path took 14.777 ns, leaving 0.238 ns of slack. The router estimated a maximum of 67.673 MHz. The existing [65 MHz board image](#uac-console-drivers-on-the-metered-tft) has a 15.221 ns CPU path. A 66.600 MHz cycle lasts 15.015 ns, so the existing route falls short by 0.206 ns.

These are isolated openXC7 builds of `arty-a7-100t-power-tft` at `e447f56` on 2026-12-29. Both experiments kept the CPU pipeline, 64-entry branch target buffer, caches, boot ROM, XADC, display and Ethernet. Only the CPU clock domain changed rate. DDR still required 83⅓ MHz. Graphics and both MII clocks each required 25 MHz.

- **66.600 MHz** used a dedicated [MMCM](https://docs.amd.com/r/en-US/pg065-clk-wiz/Configuring-Output-Clocks) in place of the CPU PLL. The buffered 100 MHz reference fed `MMCME2_BASE` with `DIVCLK_DIVIDE=5`, `CLKFBOUT_MULT_F=41.625` and `CLKOUT0_DIVIDE_F=12.5`. The SoC received 66,600,000 Hz. Netlist `39a23f11012f` used the standard mapping. Netlist `10e51434b76f` added `-nowidelut` to limit mapping to six-input LUTs.
- **66⅔ MHz** used output 4 of the existing 1 GHz PLL divided by 15, with no second generator. Netlist `92e51ccb4ef2` used 66,666,667 Hz for integer parameters. The meter counted 6,667, 6,667 and 6,666 clocks in each group of three samples to keep the 10 kHz average.

Routed estimates are in MHz. CPU slack is the required period minus the routed delay. Each run used timing weight 30, criticality exponent 4, alternate routing weights and timing-driven ripup. Rows marked “slack” also used `--router2-slack-order`.

| Clock and mapping | Seed | CPU | DDR | Graphics | MII RX | MII TX | CPU slack (ns) | Result |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| MMCM | 1 | 63.211 | 88.044 | 38.537 | 160.051 | 102.249 | -0.805 | CPU miss |
| MMCM | 2 | 64.872 | 82.298 | 41.589 | 149.745 | 114.194 | -0.400 | DDR, CPU miss |
| MMCM | 3 | 64.296 | 95.329 | 40.367 | 129.719 | 103.135 | -0.538 | CPU miss |
| MMCM | 6 | 64.185 | 93.205 | 39.701 | 160.308 | 101.071 | -0.565 | CPU miss |
| MMCM | 7 | 64.371 | 100.291 | 39.095 | 126.151 | 100.604 | -0.520 | CPU miss |
| MMCM | 12 | 65.355 | 96.339 | 38.776 | 153.988 | 107.458 | -0.286 | CPU miss |
| MMCM | 12 (slack) | 65.539 | 91.458 | 39.850 | 149.098 | 104.877 | -0.243 | CPU miss |
| MMCM, LUT6 | 1 | — | — | — | — | — | — | stopped |
| MMCM, LUT6 | 2 | 64.062 | 96.693 | 38.248 | 156.544 | 108.909 | -0.595 | CPU miss |
| MMCM, LUT6 | 3 | 65.811 | 91.777 | 39.826 | 133.387 | 112.587 | -0.180 | CPU miss |
| MMCM, LUT6 | 6 | 67.673 | 95.740 | 38.528 | 169.924 | 111.719 | +0.238 | pass |
| MMCM, LUT6 | 7 | 65.313 | 95.557 | 39.509 | 160.256 | 81.486 | -0.296 | CPU miss |
| MMCM, LUT6 | 12 | 65.617 | 95.914 | 43.163 | 147.973 | 99.059 | -0.225 | CPU miss |
| MMCM, LUT6 | 12 (slack) | 65.894 | 92.601 | 42.332 | 146.349 | 96.061 | -0.161 | CPU miss |
| PLL /15 | 2 | 68.634 | 96.219 | 40.363 | 143.493 | 100.796 | +0.430 | pass |
| PLL /15 | 3 | 63.163 | 99.840 | 38.117 | 135.355 | 99.771 | -0.832 | CPU miss |
| PLL /15 | 6 | 65.454 | 94.554 | 41.913 | 158.831 | 106.022 | -0.278 | CPU miss |
| PLL /15 | 12 | 66.751 | 95.538 | 43.731 | 160.591 | 105.910 | +0.019 | pass |

We stopped LUT6 seed 1 after 650 router iterations with timing violations still present.

All nine crossing delays passed on each successful route. At 66.600 MHz, configuration `073b3c64bf5c` had a minimum crossing margin of 5.765 ns from MII RX into the CPU. At 66⅔ MHz, seed 2 produced configuration `24e9a628e4da` with a 14.570 ns CPU path and 6.561 ns minimum crossing margin. Both configurations passed the DDR and flash wiring checks. Each decoded to 9,012 matching source frames and 436 zero-filled frames.

In RTL simulation the meter accumulated 150 samples in 999,000 clocks at 66.600 MHz and 1,000,000 clocks at 66⅔ MHz. Both energy sums matched on both runs after reset. At both CPU rates the UART exchanged all 256 byte values in each direction with a 500,000 baud peer.

The dedicated MMCM configuration later ran on the [physical board](#e1m1-at-66600-mhz). The 66⅔ MHz alternative remains a routing and simulation result.

### E1M1 at 66.600 MHz

On 2026-12-29 the Arty A7-100T booted the exact 66.600 MHz configuration in FPGA SRAM and ran three E1M1 sessions. Firmware `d673438` carries fractional [load ticks](../../firmware/nuttx/boards/common/timer_scale.h) and uses the generated timer frequency for [UAC telemetry](../../firmware/nuttx/launcher/monitor.c). The isolated guest used a 66,600,000 Hz timer, a UART divider of 133 and a handoff budget of 339,150 clocks. The default 65 MHz launcher and five stock game images rebuilt byte for byte.

The table gives independent observations for each configuration and guest. Each row pools three runs of the same pair in SRAM mode. The [game loop](../../firmware/examples/doomgeneric/console_platform.c) waits for 35 Hz game ticks. FPS counts completed draws over the active interval, including waits between draws. It does not measure uncapped rendering speed. The input includes the shared core and block RAM supply. The measurements use nominal sensor gains without idle subtraction. The two builds differ in FPGA placement, clock generation and firmware, so these readings cannot isolate the effect of clock frequency alone.

| CPU (MHz) | Configuration | UART guest | Draws | Active (s) | FPS | Input (W) | Input (mJ/draw) | Core + BRAM (mJ/draw) |
|---:|---|---|---:|---:|---:|---:|---:|---:|
| 65 | `0ac94c87920b` | `3980a9a3b3a8` | 1,582 | 45.253 | 34.959 | 3.066 | 87.702 | 8.563 |
| 66.6 | `073b3c64bf5c` | `46a5502bf323` | 1,584 | 45.308 | 34.961 | 3.073 | 87.908 | 8.552 |

The 65 MHz sessions ran first. Each launch used `doom` followed by `doom quit` after 15 seconds from status bar initialization. SW3 selected UART recovery. The ROM verified the DDR copies with digests `2b82d6c6` at 65 MHz and `c3ba21ae` at 66.600 MHz. Flash was unchanged.

| CPU (MHz) | Run | Draws | CPU clocks | Samples | 5 V (µJ) | Core + BRAM (µJ) |
|---:|---:|---:|---:|---:|---:|---:|
| 65 | 1 | 527 | 979,869,905 | 150,749 | 46,215,598 | 4,510,336 |
| 65 | 2 | 528 | 981,685,591 | 151,029 | 46,299,248 | 4,520,843 |
| 65 | 3 | 527 | 979,869,859 | 150,750 | 46,229,671 | 4,515,041 |
| 66.6 | 1 | 528 | 1,005,830,965 | 151,026 | 46,423,639 | 4,511,960 |
| 66.6 | 2 | 528 | 1,005,830,957 | 151,025 | 46,410,603 | 4,515,466 |
| 66.6 | 3 | 528 | 1,005,831,330 | 151,025 | 46,412,185 | 4,518,937 |

Every sample count agreed with the CPU timer to within one 100 µs sample. Across the three launches at 66.600 MHz, NuttX uptime advanced 55.130 s while the host measured 55.134 s. At 65 MHz the corresponding intervals were 55.060 s and 55.064 s. The [four devices](../../firmware/nuttx/README.md#console-devices) registered once each and `rdperf` returned live counters before and after each group. All six sessions returned to Home, answered a shell echo and left 1,173,064 bytes free in one block. JTAG status passed. The physical panel was unconfirmed for these runs.

### Flash installation at 66.600 MHz

On 2026-12-29 I installed configuration `073b3c64bf5c` and the two-record UAC slot `0e1cce350b9e` at `0x400000` on the Arty A7-100T. The cold guest `87f6600707d2` used firmware `d673438` and the isolated clock settings [above](#e1m1-at-66600-mhz). Two full backups matched the previous image `5cacf2ef9440`. Both writes passed programmer verification. All 16 MiB read back as expected (`ce6bfa983e4a`), including the unchanged recovery area at `0xd00000`.

With the 66.600 MHz configuration in SRAM, the CPU read and verified both records in flash. After a JTAG reset, the FPGA loaded its configuration from SPI. **SW3 was on**, so the [boot ROM](../../firmware/examples/arty-game-boot/main.c) selected UART recovery. I sent only the 979,020-byte executable from the first record. The ROM verified its DDR digest `f9b019f1`. The [launcher](../../firmware/nuttx/launcher/cold.c) then read and verified the 4,196,020-byte padded game data from flash. This run leaves automatic boot with SW3 off, a power cycle and physical panel visibility unverified.

All four console devices registered and `rdperf` reported live counters. Each E1M1 session ran for 15 seconds after status bar initialization, returned to Home, answered a shell echo and left 1,173,064 bytes free in one block. JTAG reported configuration complete with no CRC or ID error.

| Run | Draws | CPU clocks | Samples | 5 V (µJ) | Core + BRAM (µJ) |
|---:|---:|---:|---:|---:|---:|
| 1 | 527 | 1,003,983,092 | 150,748 | 46,197,906 | 4,415,800 |
| 2 | 528 | 1,005,830,264 | 151,025 | 46,285,985 | 4,439,282 |
| 3 | 528 | 1,005,830,427 | 151,025 | 46,301,279 | 4,448,045 |

Over 45.280 seconds the game completed 1,583 draws at **34.960 FPS**. The 5 V input averaged **87.672 mJ per draw**, including **8.404 mJ** on the shared core and block RAM rail. Each count agreed with the timer to within one sample. These totals cover only the SPI configuration with the UART recovery launch.

## UAC console drivers on the metered TFT

On 2026-12-29 the Arty A7-100T ran the [four console drivers](../../firmware/nuttx/README.md#console-devices) at `02ddf4e`. JTAG loaded configuration `0ac94c87920b` into FPGA SRAM. With SW3 high the recovery ROM received UART guest `3980a9a3b3a8` and verified the DDR copy before execution. Flash was unchanged.

NuttShell listed each device once and `rdperf` returned both CPU and cache counters before and after the three games. Each E1M1 run quit to Home, answered a shell echo and left 1,173,064 bytes free in one heap block. UART confirmed the state transitions. Panel visibility and physical button navigation remain unconfirmed for this run.

| Run | Draws | CPU clocks | Samples | 5 V (µJ) | Core + BRAM (µJ) |
|---|---:|---:|---:|---:|---:|
| 1 | 527 | 979,869,601 | 150,749 | 46,184,552 | 4,485,664 |
| 2 | 527 | 979,869,639 | 150,749 | 46,188,059 | 4,491,226 |
| 3 | 527 | 979,869,498 | 150,749 | 46,180,054 | 4,493,742 |
| Total | 1,581 | 2,939,608,738 | 452,247 | 138,552,665 | 13,470,632 |

At 65 MHz the three measured intervals totaled 45.225 seconds, or **34.96 FPS**. The [meter](#xadc-energy-per-frame) recorded **87.64 mJ per completed draw** at the 5 V input, including **8.52 mJ** on the shared core and block RAM rail. The 5 V input averaged 3.064 W. Each sample count agreed with the timer to within one 100 µs sample. These values include the waits between draws. The [simulator comparison](nuttx.md#console-drivers) measures work through display submission separately.

## UAC Phobos standalone boot

On 2026-12-29 the [UAC launcher](../../firmware/nuttx/README.md#tbt-console) at `96e60ff` booted from SPI with SW3 down. A full 16 MiB readback `5cacf2ef9440` matched the new two-record slot `650a87f70090` and every byte outside it. The FPGA configuration remained `0ac94c87920b`. The cold guest was `64d2f085bf5b`.

After JPROGRAM, the ROM reported `FLASH OK` at 13.05 seconds. Home and NuttShell were ready at 18.99 seconds. Both boot records came from flash. E1M1 ran for 422 draws at 34.94 FPS, then quit to Home and passed a shell echo. The [meter](#xadc-energy-per-frame) recorded 120,778 samples in 785,059,106 CPU clocks. Mean energy per draw was 87.24 mJ at the 5 V input and 8.30 mJ on the shared core and block RAM rail. The operator confirmed the panel. This run used an FPGA reset with power connected.

The [offline simulation](../../tests/firmware/check_tbt_cold.py) with both Ethernet clocks stopped matched all 21 loading states, Home, eight Hangar frames and the original E1M1 opening at the display pins. The first and last Hangar frames were 410 ms apart. Separate runs rejected a damaged game record with SW2 high and matched the recovery screen for a missing record.

## XADC energy per frame

Three E1M1 runs on `e86c6b5` averaged **87.23 mJ per completed draw** at the 5 V input and **8.23 mJ per draw** on the shared FPGA core and block RAM supply. The 5 V measurement includes that rail. These measurements cover the game loop, including work and waits between draws. They cannot isolate the CPU or the renderer alone. The table shows repeatability with nominal sensor gains. It does not establish absolute accuracy.

| Run | Draws | CPU clocks | Samples | 5 V (µJ) | Core + BRAM (µJ) |
|---|---:|---:|---:|---:|---:|
| 1 | 527 | 979,869,608 | 150,749 | 45,969,564 | 4,329,946 |
| 2 | 527 | 979,869,888 | 150,749 | 45,974,738 | 4,339,070 |
| 3 | 527 | 979,870,076 | 150,750 | 45,961,652 | 4,343,786 |
| Total | 1,581 | 2,939,609,572 | 452,248 | 137,905,954 | 13,012,802 |

The CPU timer measured 45.225 seconds at 65 MHz, giving 34.96 FPS and mean powers of 3.049 W and 0.288 W. The hardware integration count agreed with the timer to within one sample in each run. Startup and the return to Home were outside the measured intervals.

The entire 16 MiB flash readback `89589df34c74` matched the expected configuration `0ac94c87920b`, two-record slot `62c7f955dd14` and unchanged remaining bytes. Both records also passed an independent on-board read through the CPU. JPROGRAM reloaded the FPGA from SPI. SW3 was high, so the ROM entered recovery. For these three runs, USB supplied the verified executable from the first record and the launcher read the second record from flash. The cold guest digest was `70d781c1a1da`. UART confirmed Home, launch, quit and shell echo each time. The operator later confirmed the panel on the [UAC build](#uac-phobos-standalone-boot). A physical power cycle with SW3 off remains unconfirmed for that build.

### Placement and volatile test

The [metered TFT](../architecture/arty-a7-soc.md#energy-meter) uses the same clock requirements as the streaming TFT. Routed estimates are in MHz. Default denotes weight 40. Ripup uses weight 30 and timing-driven ripup. Both use criticality exponent 4 and alternate routing weights. Netlist `fcd9d93f4ff3` predates the core current clipping check. Seeds 4, 5 and 9 stopped before timing analysis when `6718f168e18c` superseded it. Mapping the meter separately produced `00f25f672353`, with seeds 6 and 12 stopped during placement. Mapping the CPU separately produced `75275425cd1c`. Seeds 3, 8 and 14 stopped when seed 2 passed. The selected route also passed all nine crossing checks and the frame decoder verified 9,448 configuration frames.

| Netlist | Placement | CPU | DDR | Graphics | MII RX | MII TX | Result |
|---|---|---:|---:|---:|---:|---:|---|
| `fcd9d93f4ff3` | ripup 1 | 63.97 | 85.52 | 42.82 | 149.05 | 73.35 | miss |
| `fcd9d93f4ff3` | ripup 2 | 63.99 | 91.58 | 36.36 | 153.61 | 83.56 | miss |
| `fcd9d93f4ff3` | ripup 3 | 63.58 | 86.04 | 37.15 | 155.62 | 90.50 | miss |
| `fcd9d93f4ff3` | ripup 6 | 63.22 | 93.33 | 40.13 | 174.70 | 90.43 | miss |
| `fcd9d93f4ff3` | ripup 12 | 62.32 | 97.80 | 36.90 | 166.61 | 94.42 | miss |
| `75275425cd1c` | ripup 1 | 62.25 | 86.32 | 39.86 | 136.86 | 100.24 | miss |
| `75275425cd1c` | ripup 2 | 65.70 | 99.83 | 37.63 | 142.03 | 99.41 | pass |
| `75275425cd1c` | ripup 6 | 64.01 | 89.78 | 40.63 | 156.05 | 110.06 | miss |
| `75275425cd1c` | ripup 7 | 63.30 | 86.33 | 39.05 | 154.23 | 106.66 | miss |
| `75275425cd1c` | ripup 12 | 63.30 | 90.65 | 39.35 | 159.82 | 112.03 | miss |
| `6718f168e18c` | ripup 1 | 62.57 | 92.82 | 38.54 | 158.63 | 93.84 | miss |
| `6718f168e18c` | ripup 2 | 63.36 | 97.29 | 38.89 | 158.88 | 100.44 | miss |
| `6718f168e18c` | ripup 3 | 62.83 | 87.48 | 41.53 | 165.81 | 97.77 | miss |
| `6718f168e18c` | default 4 | 58.06 | 83.86 | 40.97 | 170.88 | 99.25 | miss |
| `6718f168e18c` | default 5 | 60.66 | 99.02 | 42.57 | 152.23 | 90.46 | miss |
| `6718f168e18c` | ripup 6 | 63.04 | 98.03 | 43.24 | 175.93 | 94.02 | miss |
| `6718f168e18c` | ripup 7 | 62.28 | 91.16 | 40.41 | 179.82 | 92.28 | miss |
| `6718f168e18c` | ripup 8 | 63.02 | 95.17 | 40.86 | 182.82 | 78.98 | miss |
| `6718f168e18c` | ripup 10 | 63.08 | 89.94 | 37.40 | 168.44 | 102.23 | miss |
| `6718f168e18c` | ripup 11 | 63.28 | 92.31 | 41.21 | 148.37 | 101.20 | miss |
| `6718f168e18c` | ripup 12 | 61.53 | 91.07 | 35.40 | 151.88 | 85.30 | miss |
| `6718f168e18c` | ripup 13 | 62.17 | 97.42 | 39.61 | 163.61 | 85.16 | miss |
| `6718f168e18c` | ripup 14 | 63.94 | 98.14 | 38.82 | 167.20 | 95.90 | miss |
| `00f25f672353` | ripup 1 | 64.26 | 98.57 | 40.69 | 143.39 | 95.21 | miss |

The physical test used configuration `0ac94c87920b` and volatile guest `401f8f1c0ad2`. E1M1 completed 889 draws in 1,652,107,245 CPU clocks. The 254,171 integration ticks differ from the CPU timer by 4,255 clocks, less than one sample. The readings were 77,642,944 µJ at the 5 V input and 7,442,927 µJ on the shared FPGA core and block RAM supply. That gives 87.34 and 8.37 mJ per draw at 34.98 FPS. These are whole active intervals with no idle subtraction. The rail readings overlap.

## Cached game and console timing

These are routed estimates in MHz for the RTL at `5be9a28`. Netlists use SHA-256 prefixes. We tried the registered seed at timing weight 40 first. After a miss (\*) we used timing weight 30 with timing-driven ripup, trying seeds 6, 1, 2 and 3 in order until the first pass or the cutoff. The build selects the passing settings where available. CPU, DDR and graphics still require 65, 83⅓ and 25 MHz. Each MII clock requires 25 MHz.

| Image | Netlist | Placement | CPU | DDR | Graphics | MII RX | MII TX |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| `flash` | `2a7b8daf0565` | 2* | 59.73 | 87.44 | 40.98 | — | — |
| `flash` | `2a7b8daf0565` | ripup 6 | 67.78 | 93.46 | 38.68 | — | — |
| `game` | `78eaaf7ea5f4` | 4* | 60.50 | 93.76 | 44.70 | — | — |
| `game` | `78eaaf7ea5f4` | ripup 6* | 64.09 | 84.62 | 40.65 | — | — |
| `game` | `78eaaf7ea5f4` | ripup 1* | 62.05 | 85.15 | 39.04 | — | — |
| `game` | `78eaaf7ea5f4` | ripup 2* | 64.23 | 90.82 | 43.09 | — | — |
| `game` | `78eaaf7ea5f4` | ripup 3* | No report | — | — | — | — |
| `lcd` | `9ca5b4aa9e16` | 4* | 62.53 | 98.43 | 41.25 | — | — |
| `lcd` | `9ca5b4aa9e16` | ripup 6* | 64.14 | 86.46 | 37.47 | — | — |
| `lcd` | `9ca5b4aa9e16` | ripup 1* | 64.05 | 97.55 | 42.20 | — | — |
| `lcd` | `9ca5b4aa9e16` | ripup 2* | 64.20 | 87.90 | 35.17 | — | — |
| `lcd` | `9ca5b4aa9e16` | ripup 3 | 65.52 | 93.31 | 39.26 | — | — |
| `console` | `a5a2f50100af` | 4* | 56.52 | 84.65 | 40.38 | — | — |
| `console` | `a5a2f50100af` | ripup 6* | No report | — | — | — | — |

“No report” means the routing window ended before a timing estimate was available.

We found no passing route on this RTL for `game` and `console`. Existing settings remain in place.

`flash-net` (`209b403f87f2`), `console-net` (`d2703bb47c33`), and `console-lcd` (`ffad19b9c024`) were not routed on this RTL before the cutoff.

## Bring-up image timing

At `e6752f7`, all four CPU bring-up images used direct fetch and passed on their registered seeds. The lights netlist and constraints matched the existing route. The standalone DDR3 test needed seed 3 to meet 83⅓ MHz. These are routed estimates in MHz, with a star for each miss.

| Image | Netlist SHA-256 prefix | Seeds | Routed MHz |
| --- | --- | --- | --- |
| Lights | `4960f3ff8d36` | default | 359.71 |
| DDR3 | `c6992d4f866f` | 4, 1, 2, 3 | 81.75*, 79.47*, 81.94*, 83.56 |
| RD32I | `e92e022db8ca` | default | 59.51 |
| Pixels | `334ed6469eee` | 9 | 69.11 |
| RD32IMD | `cb4738a6cc27` | 8 | 69.41 |
| TP1 | `5d31c03f82e9` | 9 | 43.78 |

Earlier trials are listed in seed order. All four DDR3 reports were identical before and after the UART update in `05d0786`. Pixels seed 9 on `6c49d69c96f1` tied the router's clock constraint exactly and failed with zero slack.

| Image | Netlist SHA-256 prefix | Seeds | Routed MHz |
| --- | --- | --- | --- |
| DDR3 | `4a19abf32429` | 4, 1, 2, 3 | 81.75*, 79.47*, 81.94*, 83.56 |
| RD32I | `299aea82f372` | default | 54.23 |
| RD32I | `b380fe37e397` | default | 58.46 |
| Pixels | `2ce3fdb09d37` | 9, 1 | 61.27*, 67.73 |
| Pixels | `6c49d69c96f1` | 9, 1 | 65.00*, 65.70 |
| RD32IMD | `587d57d33076` | 8, 1, 2, 3 | 55.01*, 60.49*, 59.57*, 65.78 |
| RD32IMD | `5ef2167e018e` | 8 | 68.06 |
| TP1 | `9cc6bcea2478` | 9 | 42.74 |
| TP1 | `7fd54c2c8fc4` | 9 | 42.68 |

## NuttX Ethernet shell

The [direct-cable shell](../../firmware/nuttx/README.md#direct-ethernet-shell) used netlist `021cf89022ea` on top of `4eaae23`. These are routed clock estimates in MHz. The required CPU, DDR, graphics and two MII frequencies are 65, 83⅓, 25, 25 and 25 MHz.

| Seed | CPU | DDR | Graphics | MII RX | MII TX | Result |
|---:|---:|---:|---:|---:|---:|---|
| 1 | 62.54 | 89.81 | 39.99 | 167.08 | 83.61 | CPU miss |
| 2 | 66.52 | 97.03 | 39.86 | 157.18 | 85.34 | Packaged |
| 4 | 65.02 | 85.05 | 40.79 | 178.73 | 87.15 | Pass |

Seed 2 passed the clock crossing checks and decoded frame comparison. These estimates cover the FPGA logic. They do not measure PHY pin setup and hold.

**Simulation.** Guest `61def2faca59` left `/dev/telnet0` registered after exit. Enabling pseudo-filesystem operations restored the second login. Guest `d49dc953373a` still lost the third banner during rapid reconnects with four socket callbacks. With 32 callbacks and network logging, `52ca43e3f676` passed two 11-session Verilator runs, one with Telnet options and one without. Both exercised empty lines.

**Board, 2026-12-27 UTC.** Volatile configuration `d2587a6b3c61` and guest `52ca43e3f676` ran NuttX 13.1.1. Receipt `984b6e634673` records a 274,980-byte upload and DDR verification in 6.51 s. The 100 ms UART sleep returned in 112 ms. Flash stayed unchanged.

The direct cable negotiated 100 Mb/s full duplex. All 12 consecutive Mac Telnet sessions reached the prompt, accepted a blank Return, answered `uname -srm` and closed on `exit`. They alternated between implicit and explicit port 23. Under this load NuttX logged reuse of closing TCP connections. Two more sessions checked the shell diagnostics and `top` exit. Four subsequent ICMP echoes returned in 3.680–18.448 ms, averaging 11.834 ms. The polling driver is intended for interactive diagnostics. No throughput measurement was made.

One `rdperf` sample at the shell counted 7,024,562 clocks and 1,247,308 retired instructions, or 5.63 CPI. Instruction requests, misses and wait clocks were 7,013,034, 95 and 6,353. Data counts were 3,196, 6 and 3,308. The sample includes the idle loop and says nothing about Doom frame time.

### CPU load accounting

**Simulation.** On `81d6c7a`, the Ethernet worker woke every second tick. The SYSCLK watchdog sampled the task at that same boundary. During a quiet 300 ms UART sleep the following `cat /proc/cpuload` reported 50.0%. Counting elapsed timer cycles gave 2.4% for the same test, including startup and the shell. The following `ps` reported 0.2% for `lpwork`.

For an independent check, the RTL event trace watched retirements at `poll_mac` and `nxsched_switch_context`. Each worker interval ran from the switch before a poll to the switch after it. Twelve consecutive poll periods spanned 15,600,000 clocks in each run.

| Guest SHA-256 prefix | Accounting | Median worker clocks | Worker share of elapsed clocks |
|---|---|---:|---:|
| `52ca43e3f676` | System tick samples | 2,650 | 0.204% |
| `f5ca80a96e63` | Elapsed timer counts | 2,910 | 0.224% |

Accounting added about 260 clocks per quiet poll interval. The [idle loop](../../firmware/nuttx/arch/rd32i/src/rd32imd/idle.c) still retires a call, a return and a jump per iteration. Both samples reported 5.63 CPI.

**Board, 2026-12-27 UTC.** With the same volatile configuration and guest `f5ca80a96e63`, receipt `e1b0b63381fc` records the 274,972-byte upload. Two Telnet sessions read 0.6% and 0.7% total CPU load. Their `ps` readings for `lpwork` were 0.4% and 0.5%, including network activity. `rdperf` reported 7,024,167 clocks, 1,246,389 instructions and 5.64 CPI. Another 12 interactive logins passed the blank-line test. All four subsequent pings received replies. At 61 and 72 seconds of uptime, spanning a wrap of the 65 MHz timer’s low word, total load read 1.0% both times.

### Standalone Ethernet shell

The [standalone network build](../../firmware/nuttx/README.md#standalone-boot-and-recovery) adds the read-only NOR port to the MII console. Netlist `3bd53784ce98` uses boot ROM `473056e99c78`. The table shows routed estimates in MHz under the same constraints as the UART network build.

| Seed | CPU | DDR | Graphics | MII RX | MII TX | Result |
|---:|---:|---:|---:|---:|---:|---|
| 1 | 60.92 | 94.48 | 40.92 | 172.50 | 105.14 | CPU miss |
| 2 | 65.91 | 89.37 | 38.07 | 153.54 | 99.74 | Packaged |
| 3 | 58.25 | 89.65 | 38.57 | 181.88 | 98.76 | CPU miss |

Seed 2 passed the clock crossing checks. The decoder verified 9,012 source frames and 436 zero-filled frames.

**Simulation.** The [pin test](../../tests/firmware/check_nuttx_telnet.py) booted guest `f5ca80a96e63` from slot `06bcb1de46e6` in 68,747 NOR word reads. ARP, ICMP echo, shell diagnostics and four TCP sessions passed. SW3 skipped all reads. An oversized length and a bad payload digest each selected UART recovery.

**Board, 2026-12-27 UTC.** With FPGA configuration `e314848fb40b` in SRAM and the network slot empty, the ROM refused a stale DDR jump. UART recovery loaded NuttShell and passed `uname` and the sleep test. After the slot write, the same volatile configuration reached `FLASH OK` in 0.339 s from the start of UART observation. It started the daemon and shell without host input (receipt `cad57a047558`). Four ICMP replies and two diagnostic sessions passed.

**Standalone.** Both 16 MiB backups matched the previous Doom installation. The full readback after each write preserved the LCD game slot. Reconfiguring via JPROGRAM with no host bitstream reached `FLASH OK` in 12.276 s, then started Telnet and NuttShell without UART input (receipt `d6609de12c25`). Two earlier five-second listeners timed out before the banner. On the first reboot all four pings returned, one later than the one-second wait, and both Telnet sessions passed.

After the captured reboot, all four pings returned within 34 ms. Two diagnostic sessions, 12 interactive connections alternating implicit and explicit port 23, and two CPU load checks passed. Total CPU load read 0.8% and 0.7%, with `lpwork` at 0.6% and 0.5%. These readings include the Telnet session.

## Routed NuttX console images

The [console builds](../../firmware/nuttx/README.md#arty-bring-up) on top of `35d4b8c` enable the interrupt lines, UART queues and input pins. Routed frequency estimates below are in MHz. The board clocks remain 65, 83⅓ and 25 MHz. The two packaged images passed DDR I/O, PLL, crossing and decoded frame checks. The [board runs](#nuttx-over-uart) tested both packages.

| Image | Netlist SHA-256 prefix | Seed | CPU | DDR controller | Graphics | Result |
|---|---|---:|---:|---:|---:|---|
| Headless | `7ab8900aa78b` | 4 | 66.81 | 99.08 | 45.78 | Pass |
| LCD | `abf72282161f` | 4 | 60.63 | 87.93 | 35.19 | CPU miss |
| Headless | `8e816871a100` | 4 | 66.81 | 99.08 | 45.78 | Packaged |
| LCD | `c86af78dfc4c` | 2 | 62.33 | 95.91 | 37.10 | CPU miss |
| LCD | `c86af78dfc4c` | 3 | 65.97 | 84.51 | 42.73 | Packaged |

The first pair predates formatting the wrapper. Source locations changed in the netlist. Both headless builds produced the same configuration hash prefix `382b565161a4`. The LCD configuration starts with `fa8caf5c387d`.

## Standalone NuttX boot

The flash LCD netlist `a0b4dcd909cc` embeds boot ROM `af4df3d16c5a`. Only seed 2 met all three clock requirements. Values are routed estimates in MHz.

| Seed | CPU | DDR controller | Graphics | Result |
|---:|---:|---:|---:|---|
| 1 | 59.78 | 89.47 | 36.11 | CPU miss |
| 2 | 66.50 | 96.39 | 41.14 | Pass |
| 3 | 62.73 | 82.22 | 34.21 | CPU and DDR miss |
| 4 | 62.47 | 92.34 | 40.74 | CPU miss |
| 5 | 62.27 | 92.95 | 39.69 | CPU miss |

**Simulation.** [Flash boot](../../tests/firmware/check_nuttx_flash.py) with slot `8634f59c2227` and guest `261069e5318a` took 421,078,893 CPU clocks through the first LCD frame (6.48 s at 65 MHz). This includes 1,192,099 serial word reads and DDR verification. FPGA configuration and physical DDR calibration are outside the SoC simulation. [ROM tests](../../tests/firmware/check_flash_boot.py) exercised bad images, zero reads with SW3 and verified UART recovery.

**Board recovery.** After two matching full flash reads, JTAG loaded the independent UART configuration `382b565161a4` and guest `af45062a0eea`. NuttShell answered `uname` and returned from the timed sleep (receipt `480c41a41c9a`).

**Board, `35ecd99`.** With an empty slot, the flash-capable configuration `6183dc13ec3c` accepted a verified NuttShell upload (receipt `aadc06172978`). Reopening UART B and repeating with `--uart-only` also worked (`dc4d83e68cbe`). The latter run has no independent bitstream identity.

A fresh 16 MiB dump matched both backups before programming. The programmer verified the 4,768,396-byte slot at `0x00400000`. An independent readback matched the slot and all 12,008,820 bytes outside it, including the original power-on configuration.

**Game slot with a volatile FPGA.** JTAG loaded configuration `6183dc13ec3c` into SRAM. With no UART input, `FLASH OK` arrived 5.702 s after JTAG returned. NuttShell ran `doom`, loaded the IWAD and reached status bar initialization another 0.333 s later. All 1,324 UART bytes matched simulation (receipt `95e5565b2c2b`). UART startup and the first simulated frame have different endpoints. The operator subsequently confirmed E1M1 on the panel. The original receipt retains its unknown visibility field.

**Recovery with a valid slot.** The operator enabled SW3 and pressed RESET. Opening UART B returned `RECOVERY`. The loader answered `?` with `BOOT` and refused `G` before a new upload. The verified NuttShell image answered `uname` and woke from a timed sleep in 112.2 ms (UART-only receipt `69b461f4d669`).

**Standalone FPGA configuration.** A fresh dump matched the installed game and original FPGA configuration. After programming the 3,825,788-byte configuration at offset zero, a full readback verified the new image and all 12,951,428 unchanged bytes. With SW3 on, a JTAG reconfiguration request supplied no bitstream. The FPGA booted from flash, returned `RECOVERY` after 11.90 s, answered `BOOT` and refused a jump before upload. This measures from the host reset command returning to the UART marker, excluding game startup.

**Cold power-on.** With all switches off, the operator disconnected and reconnected USB power and confirmed that E1M1 appeared on the LCD without pressing a button. The host supplied no FPGA image, firmware or game data. UART B stayed closed to avoid a reset. This test verified automatic startup without measuring power-to-picture time.

## NuttX over UART

On 2026-12-27 UTC, the [runner](../../tools/arty/nuttx.py) at `5c5567e` loaded each FPGA image into SRAM and verified the guest in DDR before starting it. The two bitstreams were packaged from the working tree on `35d4b8c` before the board changes were committed as `1d77607`. Flash was untouched.

Both shells reported `NuttX 13.1.1 rd32i` and returned zero from `usleep 100000`. Sleep time includes the USB round trip. Transfer time includes ROM readback. Configuration, guest and receipt identifiers are SHA-256 prefixes.

| Guest | Configuration | Guest SHA | DDR digest | Transfer (s) | Sleep (ms) | Receipt |
|---|---|---|---|---:|---:|---|
| NuttShell | `382b565161a4` | `af45062a0eea` | `a813a68c` | 2.958 | 114.1 | `8efae48efd77` |
| NuttShell + Doom LCD | `fa8caf5c387d` | `ade4e1be934c` | `db4191ca` | 112.378 | 112.2 | `13eae4cf9cd0` |

The LCD guest loaded `doom1.wad` and selected episode 1, map 1. The 1,278 UART bytes from the echoed `doom` command through status bar initialization matched the [LCD simulation](nuttx.md#lcd-pickup) byte for byte. The operator confirmed the game was visible after the receipt closed with panel visibility marked `unknown`. Individual buttons were not separately confirmed.

## Routed game images on 2026-12-25

Only seed 4 met all three clock requirements in the headless sweep. The
packaged builds use seed 4 and passed DDR placement, clock crossing and
configuration checks. These are routed frequency estimates in MHz. The
operating clocks remain 65, 83⅓ and 25 MHz.

| Image | Seed | CPU | DDR controller | Graphics | Result |
| --- | ---: | ---: | ---: | ---: | --- |
| Headless | 1 | 59.74 | 91.49 | 38.81 | CPU miss |
| Headless | 2 | 62.77 | 94.43 | 38.93 | CPU miss |
| Headless | 3 | 60.01 | 90.20 | 36.26 | CPU miss |
| Headless | 4 | 65.18 | 96.89 | 43.41 | Pass |
| LCD | 4 | 66.36 | 98.61 | 37.44 | Pass |

At `452821a` the headless and LCD netlist SHA-256 prefixes were
`857730d19529` and `55515c909ed9`. The configuration SHA-256 prefixes
were `dff3891ece7a` and `5586aa228a75`. Both matched after rebuilding at
`1d6a003`. Repackaging changes the bitstream header.

Headless seed 1 also missed at 59.74 MHz on
`b473a2db` before the graphics mask change and on `8c4a712b` afterward.
The earlier successful seed 1 image used a different netlist, `1d8c0bbf`.

## Reading the DEMO1 receipts

The [December 23–24 DEMO1 archive](arty-demo1-2026-12-23-24.json) preserves the 23 structured receipts behind these tables. Match the table prefix to `receipt_sha256`, the hash of the original private JSON bytes. The extracts omit serial ports, device identifiers, local paths and game data. The seven earliest receipts lack hardware hashes, even where the notes identify a likely image. The separate [BTN0 observation](#lcd-replay-with-btn0) came from a passive UART log and has no structured receipt. In the tables, verification times come from host logs. Only timed receipts include elapsed time.

The 16 later receipts distinguish the FPGA packaging checkout (`git_commit`, `git_dirty`) from the playback checkout (`playback_commit`, `playback_dirty`). Four runs used images packaged at `114a1ec` with guests played at `6470bfe`. The extracts omit untracked file lists, target names and routed clock tables.

Each `checkpoint_sha256` entry hashes an available raw frame. We recovered 44 of 45 files. The prototype receipt `1903dbf242a3` records the final hash in `frame_sha256`, but its frame file was missing, so its checkpoint is null. No replacement was generated. Verification checked all 5,026 digests. Timing checked the final frame and measured 5,025 intervals. Only the headless run with a counter trace has a separate `frame_clocks` measurement.

`panel_visibility` is the receipt's observation. Null means the field was absent, and `unknown` means no observation was recorded. `panel_in_notes` preserves the separate early observations from the [LCD test notes](arty-games.md#lcd-playback). See [earlier runs](#earlier-runs) for the two LCD runs that measured the same rounded rate with different visual outcomes.

## DEMO1 on 2026-12-25

The Arty played all 5,026 frames with TP1 at 25 MHz and the CPU at 65 MHz.
Each output has one verification pass and one uninterrupted timing pass.
The [four receipts](arty-demo1-2026-12-25.json) identify the seed 4 images
packaged at `1d6a003` and played at `f62cbf9`. Both checkouts were clean.
The netlist can contain absolute source paths. Compare configuration hashes
across checkouts.

| Output | FPGA target | Seed | Bitstream | Configuration | Guest | Simulation FPS | Host FPS |
|---|---|---:|---|---|---|---:|---:|
| LCD classic, fast | `arty-a7-100t-lcd` | 4 | `1a5a55655795` | `5586aa228a75` | `11bf401ee8eb` | 42.568 | 42.580 |
| Headless | `arty-a7-100t-game` | 4 | `6b5bf6927aaf` | `dff3891ece7a` | `6b784b46ce7b` | 59.944 | 60.110 |

| UTC | Receipt | Output | Mode | Digests checked | Frame numbers read back | Seconds | Host FPS | Panel |
|---|---|---|---|---:|---|---:|---:|---|
| 19:37:10 | `977f084b3a6d` | LCD | Verify | 5,026 | 1, 40, 5026 | — | — | Unknown |
| 19:43:01 | `56945e7cd4d5` | LCD | Timed | 0 | 5026 | 118.012 | 42.580 | Unknown |
| 19:48:37 | `b29dee8d5889` | Headless | Verify | 5,026 | 1, 40, 5026 | — | — | — |
| 19:52:08 | `0b565abe8e95` | Headless | Timed | 0 | 5026 | 83.597 | 60.110 | — |

All checked digests and raw buffers matched the native reference. Host rates
use 5,025 UART intervals. LCD simulation measures completed SPI transfers.
Both LCD receipts record unknown visibility. Just after the timed run
`56945e7cd4d5`, the operator separately reported “Finished. Looks great”.
Only part of the verification pass was observed.

### Headless frame intervals

| Source | CPU clocks | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late at 35 Hz |
|---|---:|---:|---:|---:|---:|---:|---:|
| Arty counter 0b565abe8e95 | 5,433,507,672 | 60.113 | 16.635 | 24.347 | 27.469 | 33.071 (4,054) | 25 |
| Simulation | 5,448,799,803 | 59.944 | 16.682 | 24.403 | 27.561 | 33.172 (4,054) | 26 |

The guest counter wrapped once. Simulation identified all 25 hardware misses
and one extra at frame 4,102. The largest absolute interval difference was
0.115 ms at frame 4,106. LCD hardware supplied no per-frame counter trace.

### Interrupted upload

In one recovery trial, the test harness interrupted the LCD upload after 2 MiB
of acknowledged blocks. The loader recorded the failed transfer and kept the
previous successful result. The same command started again 0.034 s after the
interrupt, reprogrammed volatile SRAM and verified the full DDR upload at
137.718 s. Frame 250 arrived at 149.421 s without a manual reset.

## DEMO1 on 2026-12-24

### LCD replay with BTN0

The [standalone player](../architecture/arty-a7-lcd.md#restart-with-btn0) adds a synchronized button and a pending request bit to the LCD image. The four placements below used netlist `98615c45fdcd`. The clock requirements remain 65 MHz for the CPU, 83⅓ MHz for the DDR controller and 25 MHz for graphics.

| Seed | CPU MHz | DDR controller MHz | Graphics MHz | Timing |
|---:|---:|---:|---:|---|
| 1 | 62.79 | 92.11 | 37.06 | CPU missed |
| 2 | 65.19 | 97.59 | 40.67 | Passed |
| 3 | 64.41 | 87.00 | 36.98 | CPU missed |
| 4 | 66.36 | 98.61 | 37.44 | Passed, selected |

Seed 4 gave the largest CPU margin. It passed the crossing and configuration checks. The build used bitstream `e3aad2a58172`, configuration `5586aa228a75` and guest `11bf401ee8eb`. The guest now accepts a standalone play command and can restart Doom from the image in DDR. Both headless guest hashes stayed unchanged.

**The board played a complete recording at 42.58 FPS after three restarts.** With one verified DDR upload and the classic fast window, a passive UART reader observed restarts after frames 3,730, 3,154 and 1,933. The operator confirmed the opening scene returned on the panel. The first frame marker followed each `PLAY` marker by 0.463–0.465 seconds. That interval excludes button debounce and the wait for the current transfer.

The final run sent all 5,026 consecutive markers and `DONE`. The host measured 118.011 seconds between markers 1 and 5,026. Standalone playback sends no frame digests and does no host readback. This is a UART throughput measurement. It cannot establish the panel's internal refresh rate.

#### Replay and timing in simulation

The full LCD replay test checked 5,026 frames against the existing native digests, waited at the last frame, restarted, then restarted again during playback. All 5,043 frames across those runs matched. The timed simulation independently matched all 5,026 digests. Both runs used one DDR preload each.

| LCD timed simulation | SPI clocks | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late |
|---|---:|---:|---:|---:|---:|---:|---:|
| [Merged renderer](arty-demo1-software.md), `44488433acc8` | 7,673,137,938 | 42.57 | 23.492 | 25.078 | 28.311 | 35.064 (2) | 44 |
| BTN0, `11bf401ee8eb` | 7,672,963,164 | 42.57 | 23.492 | 25.079 | 28.315 | 35.046 (2) | 45 |

Frame 2,528 was the sole new miss at 35 Hz. It went from 28.5684 to 28.5726 ms, about 1.2 µs over budget. The new guest checks whether playback is interactive between tics. Across 5,025 intervals it retired 2,091,284,168 instructions between UART markers, up 32,960, while total time between SPI completions fell by 174,774 CPU clocks.

### TP1 frame counters at `ac574a6`

The headless guest sampled the CPU clock counter inside each frame marker. It did no hashing or host round trips during timed playback. This table compares those samples with the independently timed UART stop bits in the [matching Verilator run](arty-frame-counters.md#full-tp1-simulation).

| Headless measurement | Clocks | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late |
|---|---:|---:|---:|---:|---:|---:|---:|
| Arty counter 94917ee5be6a | 6,272,218,628 | 52.075 | 19.203 | 29.111 | 32.932 | 38.124 (4,054) | 293 |
| Simulation | 6,287,535,200 | 51.948 | 19.250 | 29.178 | 33.032 | 38.215 (4,054) | 299 |

All 293 frames that missed the deadline on hardware also missed in simulation. Six others missed only in simulation. The largest absolute difference for any frame was 0.122 ms at frame 4,246. Frames 4,001–4,100 averaged 24.715 ms on hardware, with 30 misses. Both measurements identified the same five slowest frames in the same order.

The two post-playback reads of the 20,104-byte counter log matched. The log SHA-256 starts with `ba265812043b`. The counter wrapped once. Subtracting each adjacent pair modulo 2³² and summing in a wider accumulator gives 96.495671 seconds. The host timer measured 96.492099 seconds, including USB timing uncertainty.

#### Image and run identities

Both FPGA packages and guests came from a clean `ac574a6` tree. Each image uses the [64-entry predictor and iterative multiplier](arty-frame-counters.md#placement-with-counter-snapshots). Hashes are SHA-256 prefixes. Host FPS uses completed UART markers. The LCD simulation measures completed SPI transfers. The board has no per-frame scanout log, and panel visibility was unobserved.

| Output | FPGA target | Seed | Bitstream | Configuration | Guest | Simulation FPS | Host FPS |
|---|---|---:|---|---|---|---:|---:|
| Headless | `arty-a7-100t-game` | 1 | `ed7922b0a754` | `eff3246c5f5d` | `7cdcdd1c6466` | 51.95 | 52.077 |
| LCD classic, fast | `arty-a7-100t-lcd` | 1 | `f89960d4a768` | `247615d5153e` | `c48825023700` | 41.11 | 41.147 |

Both verification passes matched the native digest stream `45559a1c5a3e` and the three 64,000-byte checkpoints. Their elapsed times include hashing, acknowledgements and readback. Both timed passes checked every marker and the final raw buffer. Receipt times are UTC on December 24.

| UTC | Receipt | Output | Mode | Digests checked | Frame numbers read back | Seconds | Host FPS | Panel |
|---|---|---|---|---:|---|---:|---:|---|
| 14:38:50 | `a419c393b15d` | Headless | Verify | 5,026 | 1, 40, 5026 | 194.833 | 25.791 | — |
| 14:42:40 | `94917ee5be6a` | Headless | Timed | 0 | 5026 | 96.492 | 52.077 | — |
| 14:48:27 | `707e56dc6542` | LCD | Verify | 5,026 | 1, 40, 5026 | 198.368 | 25.332 | Unknown |
| 14:52:58 | `59f6d05bb416` | LCD | Timed | 0 | 5026 | 122.124 | 41.147 | Unknown |

### TP1 branch prediction at `daac590`

Across 5,025 uninterrupted intervals, the 64-entry predictor saved 9.84 seconds headless (9.25%) and 4.56 seconds with LCD output (3.60%) compared with the [same guests without the predictor](#tp1-sprite-and-plane-staging-at-6470bfe). The CPU ran at 65 MHz in both builds.

| Output | FPGA target | Seed | Bitstream | Configuration | Guest | Simulation FPS | Board FPS |
|---|---|---:|---|---|---|---:|---:|
| Headless | `arty-a7-100t-game` | 3 | `e2581fbb1d60` | `a1d011c9797e` | `5be3c6612a6b` | 51.92 | 52.06 |
| LCD classic, fast | `arty-a7-100t-lcd` | 2 | `c99f4e1af988` | `f21e65ec8bab` | `4580dd4efc71` | 41.11 | 41.15 |

Both images passed the DDR I/O, clock, crossing and configuration frame checks. The [predictor comparison](arty-branch-prediction.md) lists all 42 placements, including misses. The [receipts](#read-a-new-run) identify clean tracked sources at packaging and playback. Hashes are SHA-256 prefixes. The board rates use UART markers from one timed pass per image. Only simulation measured individual frame times and deadline misses.

| UTC | Receipt | Output | Mode | Digests checked | Frame numbers read back | Seconds | FPS | Panel |
|---|---|---|---|---:|---|---:|---:|---|
| 08:59:47 | `726200fca768` | Headless | Verify | 5,026 | 1, 40, 5026 | 196.674 | 25.55 | — |
| 09:05:01 | `09bdaa2ffced` | Headless | Timed | 0 | 5026 | 96.525 | 52.06 | — |
| 09:10:47 | `d758d3ba4a49` | LCD | Verify | 5,026 | 1, 40, 5026 | 199.569 | 25.18 | Unknown |
| 09:15:15 | `a02daf43e583` | LCD | Timed | 0 | 5026 | 122.124 | 41.15 | Unknown |

Both verification passes matched the native digest stream `45559a1c5a3e` and all three 64,000-byte buffers. Their timings include the host checks and readbacks between markers. All four passes matched the final buffer `0d12be0dfcb4`. No one observed the panel.

### TP1 sprite and plane staging at `6470bfe`

These runs measured both firmware changes together on the [same FPGA images as December 23](#demo1-on-2026-12-23). Each output had one verification pass and one timed pass. No one observed the panel.

| Output | FPGA target | Seed | Bitstream | Configuration | Guest | Simulation FPS | Board FPS |
|---|---|---:|---|---|---|---:|---:|
| Headless | `arty-a7-100t-game` | 4 | `8e7ce28b723f` | `260dd3a576e6` | `5be3c6612a6b` | 47.13 | 47.24 |
| LCD classic, fast | `arty-a7-100t-lcd` | 3 | `4a7b193d35ab` | `e0dc59702060` | `4580dd4efc71` | 39.63 | 39.67 |

The [receipts](#read-a-new-run) identify clean tracked sources at packaging (`114a1ec`) and playback (`6470bfe`). Hashes are SHA-256 prefixes. Both images passed the DDR I/O, clock, crossing and configuration frame checks again. The board rates from UART markers were 0.24% and 0.10% above the [simulated rates](arty-games.md#aligned-plane-edges). Only simulation measured individual frame times and deadline misses.

| UTC | Receipt | Output | Mode | Digests checked | Frame numbers read back | Seconds | FPS | Panel |
|---|---|---|---|---:|---|---:|---:|---|
| 06:00:45 | `4be066a8eb84` | Headless | Verify | 5,026 | 1, 40, 5026 | 211.360 | 23.77 | — |
| 06:04:38 | `8fa1f8e61c3c` | Headless | Timed | 0 | 5026 | 106.364 | 47.24 | — |
| 06:10:39 | `c571774f798e` | LCD | Verify | 5,026 | 1, 40, 5026 | 213.937 | 23.49 | Unknown |
| 06:15:11 | `b93efe4449a1` | LCD | Timed | 0 | 5026 | 126.684 | 39.67 | Unknown |

Both verification runs matched the native digest stream `45559a1c5a3e` and all three 64,000-byte buffers. Their elapsed times include host checks, two readbacks and acknowledgments between the first and last markers. All four runs matched the final buffer `0d12be0dfcb4`.

## DEMO1 on 2026-12-23

### TP1 at `114a1ec`

The LCD took 0.017 seconds longer over 5,025 intervals than the [revised seed 1 run](#earlier-runs) with the same guest binary. One timing pass per build cannot establish a change in performance or a worst-case frame time.

| Output | FPGA target | Seed | Bitstream | Configuration | Guest |
|---|---|---:|---|---|---|
| Headless | `arty-a7-100t-game` | 4 | `8e7ce28b723f` | `260dd3a576e6` | `3efa1d4a696b` |
| LCD classic, fast | `arty-a7-100t-lcd` | 3 | `4a7b193d35ab` | `e0dc59702060` | `2c0ab7596dba` |

The four [receipts](#read-a-new-run) identify clean tracked sources at packaging and playback. Hashes here are SHA-256 prefixes. Both images reproduce the [selected placements](#placement-with-portable-memory-leaves). The LCD displayed 240 × 180 pixels with 32.5 MHz pixel transfers and 8.125 MHz commands. An observer watched both LCD runs and reported lag during verification and smooth timed playback.

| UTC | Receipt | Output | Mode | Digests checked | Frame numbers read back | Seconds | FPS | Panel |
|---|---|---|---|---:|---|---:|---:|---|
| 22:10:59 | `cca57bc905a4` | Headless | Verify | 5,026 | 1, 40, 5026 | 219.249 | 22.92 | — |
| 22:14:57 | `ddb077d5d307` | Headless | Timed | 0 | 5026 | 112.236 | 44.77 | — |
| 22:20:57 | `923bb578477a` | LCD | Verify | 5,026 | 1, 40, 5026 | 223.345 | 22.50 | Pass |
| 22:26:03 | `bfbbedfb5dc8` | LCD | Timed | 0 | 5026 | 130.379 | 38.54 | Pass |

Both verification runs matched the native digest stream `45559a1c5a3e`. All four matched the final 64,000-byte index buffer `0d12be0dfcb4`. Each interval measurement starts at the first complete UART frame marker and ends at the last. Verification rates come from the host logs and include digest checks, two buffer transfers and per-frame acknowledgments. Only the timed receipts measure [uninterrupted playback](../architecture/arty-a7-demo1.md).

### Earlier runs

The original headless result used seed 1. There is no recorded board run for the intervening seed 3 headless build. The revised fast LCD run stayed visible through the last frame. The prototype went black at the same rounded rate. Their receipt prefixes and panel observations distinguish the two runs below.

Each row identifies one historical `receipt.json` by UTC time and SHA-256 prefix. Verification compared all 5,026 native digests and all 64,000 indices at frames 1, 40 and 5,026. Timing measured 5,025 intervals between UART markers and checked only the final index buffer. Panel observations come from the [LCD test notes](arty-games.md#lcd-playback). UART success alone cannot establish visibility.

| UTC | Receipt | Output | Guest SHA-256 | Bitstream SHA-256 | Check | Seconds | FPS | Panel |
|---|---|---|---|---|---|---:|---:|---|
| 17:58:12 | `3cd656a6d6be` | Headless TP1 | `3efa1d4a696b` | `f9fe60fee00c` | Verify | — | — | Unknown |
| 18:02:02 | `79e6231f444f` | Headless TP1 | `3efa1d4a696b` | `f9fe60fee00c` | Timed | 112.242 | 44.77 | Unknown |
| 18:08:49 | `06b22e3ea9bd` | Headless CPU | `3a538ebdcd5d` | `f9fe60fee00c` | Verify | — | — | Unknown |
| 18:13:39 | `0f89ba113a38` | Headless CPU | `3a538ebdcd5d` | `f9fe60fee00c` | Timed | 172.041 | 29.21 | Unknown |
| 18:44:22 | `1903dbf242a3` | LCD classic, fast prototype | `2c0ab7596dba` | Unknown | Timed | 130.347 | 38.55 | Fail |
| 18:50:59 | `71a43ef9d5fc` | LCD classic, medium | `2c0ab7596dba` | Unknown | Verify | — | — | Pass |
| 18:55:25 | `80c1a1b4efa3` | LCD classic, fast revised | `2c0ab7596dba` | `c0bb8a2e9e85` | Timed | 130.363 | 38.55 | Pass |

### Hardware evidence

The original receipts recorded the guest hash but omitted hardware identity. The [headless measurements](arty-games.md#tp1-hardware-results) and [LCD measurements](arty-games.md#lcd-playback) at `6d2ead0` identify the following builds. Frequencies are routed estimates. The configured CPU, DDR controller and graphics clocks were 65, 83.33 and 25 MHz.

| FPGA target at the time | Bitstream SHA-256 prefix | Seed | CPU MHz | DDR MHz | Graphics MHz |
|---|---|---:|---:|---:|---:|
| `arty-a7-100t-e1m1` | `f9fe60fee00c` | 1 | 70.59 | 91.89 | 40.47 |
| `arty-a7-100t-lcd` | `c0bb8a2e9e85` | 1 | 69.54 | 94.65 | 38.82 |

The SHA-256 of the configuration payload (field `e` of the Series 7 bitstream) identifies hardware across repacks. Headless file `f9fe60fee00c` has payload `da6ff47997e1ed73dd4e54e4659960c16c7c9009e882a865d486099edf5520e2`. LCD file `c0bb8a2e9e85` and its repack `41d66a969463` have the same payload `3bf4374332db61d4676147f3b38ae0df5492abfd29294a3d75398ffa71f794d4`. Their headers differ only in the time of generation.

The source commit and dirty state of each run are unknown. The prototype and medium runs also lack a documented bitstream prefix, seed and route estimates. The medium verification ran at 16.25 MHz. The revised timing run used 8.125 MHz commands and 32.5 MHz pixels. No full digest pass is recorded for that revised image.

All seven receipts match the native final buffer SHA-256 prefix `0d12be0dfcb4`. The three verification receipts match the native digest stream prefix `45559a1c5a3e`.

## Read a new run

For a full verification and timing pair, collect the [public exports](../architecture/arty-a7-demo1.md) in a JSON array named `arty-demo1-YYYY-MM-DD.json`. Use the image and run tables above. Identify each counter row with `Arty counter` followed by the timed receipt prefix. Use a dash for unavailable host times. Run `check-host` to compare the tables with their receipts.

Before programming, the loader checks the packaged bitstream, the guest and its inputs. DEMO1 uses [pinned images and native references](../../firmware/examples/doomgeneric/demo1-pins.json). Each FPGA write starts a private journal in `build/targets/<bitstream-target>/hardware/attempts/<attempt_id>.json`. A run receipt carries the same ID. A journal stuck at `running` indicates an incomplete attempt. Standalone playback records the start only.

The [bring-up tool](../../tools/arty/bringup.py) checks the packaged `image.json` against both the bitstream and the route report before loading a copy named by its SHA-256. The manifest records the target, part, seed, per-clock constraints and routed estimates in MHz, netlist and boot memory hashes, and Git revision and dirty flag at packaging. A seed of `default` means no explicit nextpnr seed was supplied. The [packager](../../tools/arty/bitstream.py) records both the complete file hash for the loader and the configuration hash for hardware comparisons. The receipt also records the checkout at run time. In both records, `git_dirty` covers staged and unstaged tracked changes. Review `git_untracked` for additional source files. A UART-only upload to an already programmed FPGA leaves its hardware identity unknown.

Each mode keeps `runs/<UTC>-<id>/result.json` and its frame files in the existing output directory. A successful run advances `latest`. The original `receipt.json` and frame paths follow it. The standalone DDR test keeps its `hardware-ddr3.json` alias. A failed hardware check records `failure.json` and leaves the previous result selected.

For an observed LCD run, add `--ask-panel` and enter `pass`, `fail` or `unknown` after playback. A failure keeps the previous successful receipt. Without an observation the panel field stays unknown, even when every pixel matches.

## Placement after reset qualification

The reset sequencer at `d3dced6` qualifies calibration before it crosses clock domains. These nextpnr results include every placement tried on that change. Frequencies are routed estimates in MHz. A pass requires CPU ≥ 65, DDR controller ≥ 83⅓ and graphics ≥ 25, plus the interdomain delay checks. No board measurement is implied.

| Image | Seed | CPU | DDR | Graphics | Result |
|---|---:|---:|---:|---:|---|
| Headless | 1 | 57.53 | 96.33 | 41.49 | CPU miss |
| Headless | 2 | 68.06 | 94.36 | 42.25 | Pass |
| Headless | 3 | 60.44 | 81.13 | 38.68 | CPU and DDR miss |
| Headless | 4 | 61.92 | 89.99 | 42.40 | CPU miss |
| LCD | 1 | 62.30 | 86.84 | 37.12 | CPU miss |
| LCD | 2 | 60.82 | 92.21 | 35.62 | CPU miss |
| LCD | 3 | 64.94 | 85.53 | 39.17 | CPU miss |
| LCD | 4 | 66.23 | 80.46 | 37.15 | DDR miss |
| LCD | 5 | 67.07 | 93.83 | 38.99 | Pass |
| LCD | 6 | 65.57 | 88.77 | 40.15 | Pass |
| LCD | 7 | 64.03 | 88.22 | 39.14 | CPU miss |

For the common seeds 1–4, headless passed 1/4 with median CPU 61.18 MHz. LCD passed 0/4 with median CPU 63.62 MHz. The extra LCD attempts passed 2/3. These results show sensitivity to placement. They do not isolate the reset change from other differences in the netlist.

The headless and LCD netlist SHA-256 prefixes were `9c3b4c7ce0d8` and `91a97a0b1542`. At `89336d9` the explicit LCD clock parameter left all mapped cells and connections unchanged. The normal targets reproduced the selected routes and configuration payload hashes, headless seed 2 `8487d08ea950` and LCD seed 5 `55cfeec298e1`.

## Generated address decode

After `021f1da`, the physical map supplies the bases, masks and early-access policy. These are the complete placements for netlists `5c9696963fc9` (headless) and `729419b7c040` (LCD). The firmware-view separation in `0c9e7fc` produced byte-identical FPGA netlists.

| Image | Seed | CPU MHz | DDR MHz | Graphics MHz | Result |
|---|---:|---:|---:|---:|---|
| Headless | 1 | 63.00 | 94.12 | 41.30 | CPU miss |
| Headless | 2 | 72.32 | 87.03 | 42.59 | Pass |
| Headless | 3 | 66.70 | 88.78 | 39.25 | Pass |
| Headless | 4 | 67.87 | 89.02 | 38.46 | Pass |
| LCD | 1 | 70.55 | 92.58 | 39.07 | Pass |
| LCD | 2 | 60.05 | 96.81 | 41.78 | CPU miss |
| LCD | 3 | 69.52 | 89.81 | 39.82 | Pass |
| LCD | 4 | 72.97 | 93.21 | 40.71 | Pass |
| LCD | 5 | 68.22 | 86.96 | 39.21 | Pass |

For seeds 1–4, headless went from 1/4 to 3/4 passes and median CPU from 61.18 to 67.28 MHz. LCD went from 0/4 to 3/4 and 63.62 to 70.03 MHz. The extra LCD seed 5 also passed. Medians use unrounded route reports. The selected placements passed the crossing and DDR I/O checks and all 9,448 configuration frames. The hashes below identify the packaged files in this sweep. These are build results only.

| Image | Seed | Bitstream SHA-256 prefix | Configuration SHA-256 prefix |
|---|---:|---|---|
| Headless | 2 | `df580ca22a11` | `36dc225787c3` |
| LCD | 1 | `9d0a3489f0d0` | `740acbabf587` |

## Placement with the shared CPU binding

At `32c22eb` the headless netlist is `a698b1a76c16` and the LCD netlist is `e7290137cfe2`. The comparison with the preceding change includes all four placements per image, including failed routes. Frequencies are nextpnr estimates in MHz.

| Image | Passes before | Passes after | Median CPU before | Median CPU after |
|---|---:|---:|---:|---:|
| Headless | 3/4 | 2/4 | 67.28 | 65.37 |
| LCD | 3/4 | 1/4 | 70.03 | 62.75 |

| Image | Seed | CPU MHz | DDR MHz | Graphics MHz | Result |
|---|---:|---:|---:|---:|---|
| Headless | 1 | 57.24 | 88.34 | 36.12 | CPU miss |
| Headless | 2 | 74.55 | 92.36 | 41.28 | Pass |
| Headless | 3 | 70.31 | 83.80 | 38.46 | Pass |
| Headless | 4 | 60.43 | 90.82 | 36.43 | CPU miss |
| LCD | 1 | 65.39 | 95.03 | 39.13 | Pass |
| LCD | 2 | 63.26 | 92.20 | 34.65 | CPU miss |
| LCD | 3 | 60.20 | 92.31 | 40.13 | CPU miss |
| LCD | 4 | 62.25 | 93.15 | 36.77 | CPU miss |

Both selected images passed the clock, crossing, DDR I/O and 9,448-frame configuration checks. These hashes identify the build products. Board playback remains unmeasured for these images.

| Image | Seed | Bitstream SHA-256 prefix | Configuration SHA-256 prefix |
|---|---:|---|---|
| Headless | 2 | `f30aa76391aa` | `be28f6675701` |
| LCD | 1 | `011c228657bc` | `c4ea9e9bfcd3` |

The selected seeds still meet the original constraints. Placement became less reliable in this sweep. Only one LCD placement cleared 65 MHz and its CPU margin is 0.39 MHz. The shared binding preserved the TP1 reference interval of 39,427,143 clocks and 14,178,844 retired instructions over frames 2–40.

## Placement with portable memory leaves

At `18f1b63` the headless netlist is `1b1d2960dcf2` and the LCD netlist is `7feb1e5e1b14`. The comparison with the preceding change includes all four placements per image, including failed routes. Frequencies are nextpnr estimates in MHz.

| Image | Passes before | Passes after | Median CPU before | Median CPU after |
|---|---:|---:|---:|---:|
| Headless | 2/4 | 1/4 | 65.37 | 63.50 |
| LCD | 1/4 | 3/4 | 62.75 | 67.05 |

| Image | Seed | CPU MHz | DDR MHz | Graphics MHz | Result |
|---|---:|---:|---:|---:|---|
| Headless | 1 | 62.75 | 81.37 | 38.23 | CPU, DDR miss |
| Headless | 2 | 63.20 | 96.40 | 38.21 | CPU miss |
| Headless | 3 | 63.80 | 90.82 | 41.85 | CPU miss |
| Headless | 4 | 66.15 | 92.43 | 43.05 | Pass |
| LCD | 1 | 62.15 | 95.95 | 41.41 | CPU miss |
| LCD | 2 | 65.79 | 97.19 | 39.12 | Pass |
| LCD | 3 | 69.57 | 99.75 | 35.10 | Pass |
| LCD | 4 | 68.31 | 96.54 | 40.04 | Pass |

Both selected images passed the clock, crossing, DDR I/O and 9,448-frame configuration checks. The [board runs at `114a1ec`](#tp1-at-114a1ec) used repackaged images with matching configuration hashes. The full file hashes below identify the earlier packages.

| Image | Seed | Bitstream SHA-256 prefix | Configuration SHA-256 prefix |
|---|---:|---|---|
| Headless | 4 | `1066f771897b` | `260dd3a576e6` |
| LCD | 3 | `b400b65cc872` | `e0dc59702060` |

Each image now uses the passing seed with the most CPU margin among seeds 1–4. Headless has 1.15 MHz of margin and stays sensitive to placement. LCD has 4.57 MHz. The FPGA RAM counts were unchanged. The TP1 reference interval still measured 39,427,143 clocks and 14,178,844 retired. The SPI simulation matched three digests and 57,600 pixels.

| Image | RAMB36 | RAMB18 | Generic logic cells | Memory macros | Bits in macros |
|---|---:|---:|---:|---:|---:|
| Headless | 100 | 18 | 61,412 | 51 | 3,588,096 |
| LCD | 116 | 20 | 63,189 | 53 | 4,120,576 |

The RAM columns count routed FPGA primitives in the full design. The last three columns come from a separate [portable estimate](../architecture/arty-a7-soc.md#portable-memory-boundary) of the cached SoC with boot PC zero, excluding the board wrapper. Generic cells count Yosys gates and registers after flattening, with the memory instances and scope metadata excluded.
