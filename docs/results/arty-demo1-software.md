# Faster DEMO1 playback on TP1

**DEMO1 missed 273 fewer deadlines headless and 318 fewer on LCD. No frame became newly late on either output.** Both p99 times are now under the 35 Hz budget of 28.57 ms. These results come from simulation. We did no new FPGA placement, routing or board runs.

| Output and guest | Late | Newly late | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) |
|---|---:|---:|---:|---:|---:|---:|---:|
| Headless, main | 299 | — | 51.95 | 19.250 | 29.178 | 33.032 | 38.215 (4,054) |
| Headless, revised | **26** | 0 | **59.94** | 16.682 | 24.403 | 27.561 | 33.172 (4,054) |
| LCD, main | 362 | — | 41.11 | 24.322 | 29.842 | 33.686 | 38.940 (4,054) |
| LCD, revised | **44** | 0 | **42.57** | 23.492 | 25.078 | 28.311 | 35.064 (2) |

In frames 4,001–4,100, headless misses fell from 30 to one and LCD misses from 34 to four. Frame 4,054 still took 33.987 ms on the LCD. Frame 2 improved from 37.646 to 35.064 ms and became the longest LCD interval.

## How to read the comparison

Each timed Verilator run used the same 65 MHz RD32IMD with 64 branch targets, iterative Booth multiplier, 83⅓ MHz DDR controller and 25 MHz TP1. The CPU and caches kept the [merged settings](arty-frame-counters.md#full-tp1-simulation) from `b14f5aa`. The baseline traces reproduced every archived UART clock, retirement count and LCD completion timestamp.

Each run checked all 5,026 frames against the existing native digest stream. Its SHA-256 is `45559a1c5a3ec91ec44e4045daba462c5feb0598adee3aa76693941cf35b3824`. The native files were preserved. Frame 1 sets the initial timestamp. For frames 2 through 5,026, measure the gap between UART markers headless and between completed SPI transfers on LCD. FPS is 5,025 divided by elapsed seconds. Percentiles use nearest rank. A frame is late when `elapsed_clocks * 35 > 65000000`. A newly late frame exceeded this budget after the change and met it on the same output on main.

| Output and guest | Guest SHA-256 prefix | UART clocks | Retired | CPI |
|---|---|---:|---:|---:|
| Headless, main | `7cdcdd1c6466` | 6,287,535,200 | 2,501,447,864 | 2.513558 |
| Headless, revised | `6b784b46ce7b` | 5,448,799,803 | 2,089,883,529 | 2.607227 |
| LCD, main | `c48825023700` | 7,944,243,265 | 2,502,845,466 | 3.174085 |
| LCD, revised | `44488433acc8` | 7,673,137,933 | 2,091,251,208 | 3.669161 |

CPI uses UART markers on both outputs. The LCD frame times use 7,944,243,266 clocks between SPI completions on main and 7,673,137,938 after the change. The revised headless guest's own clock intervals agreed with the UART observer within 16 clocks.

## What changed

The [renderer](../architecture/arty-a7-demo1.md#cpu-work-around-tp1) matches sample storage alignment to the source, copies aligned blocks and fills aligned words. It uses 16 plane records with independent lifetimes for the eight flats. Three further changes reduce work on the CPU. The fuzz loop reuses the previous pixel. Colormap initialization refreshes its copy of row six on every load. The wall loop keeps segment state local. Short walls can use resident lump bytes immediately.

| Headless guest | FPS | Mean ms | p99 ms | Late |
|---|---:|---:|---:|---:|
| Main | 51.95 | 19.250 | 33.032 | 299 |
| Copy, fill and staging changes | 55.13 | 18.138 | 31.270 | 158 |
| Plus all three renderer changes | 59.94 | 16.682 | 27.561 | 26 |

The staging changes removed 141 misses and the three renderer changes removed another 132. These are cumulative measurements. Code layout, cache behavior and polling can all change between binaries.

### Work per frame

**Every headless interval got faster.** The CPU retired 411,564,335 fewer instructions across the replay. Although CPI rose, total time fell 13.34%. TP1 executed the same 5,111,295 commands and drew the same 298,739,352 pixels. Its command, pixel and SRAM grant counts matched main at every frame boundary.

| Headless simulation | TP1 busy | CPU waiting for FIFO space | CPU polling busy fences | CPU outside those waits |
|---|---:|---:|---:|---:|
| Main | 25.74% | 0.488 ms | 0.797 ms | 17.966 ms |
| Revised | 29.62% | 1.166 ms | 0.251 ms | 15.265 ms |

Busy time counts graphics clocks with queued or active setup or pixel work, counting overlap once. The CPU times are means per UART interval. The CPU now waits longer for space to submit work and spends less time polling. Most of the saving comes from the time outside those waits, which includes CPU execution and memory stalls.

On the 26 remaining late intervals TP1 was 19.34% busy. Even subtracting both waits with all other work held fixed leaves 13 intervals over budget. Frame 4,054 alone spent 31.420 ms outside those waits.

### LCD cadence

The revised LCD guest waited 6.121 ms per frame to submit PRESENT and another 0.640 ms for the snapshot. The SPI link set the pace for most frames. Of 5,025 intervals, 4,471 took exactly 1,511,135 or 1,511,136 CPU clocks (23.248 ms), up from 3,602 on main. Faster rendering helped the slow scenes more than the average FPS suggests. The 856 intervals that got longer each grew by one CPU clock, about 15 ns.

## Unchanged status bar numbers

Doom redrew all eleven status bar numbers on every frame. The [status bar patch](../../firmware/examples/doomgeneric/patches/demo1-status-bar.patch) skips a number when its value is unchanged and the bar needs no full refresh, as Doom already does for the icons and percent signs. **Every headless interval got faster, none became newly late and all 5,026 digests matched native Doom.** These are simulations of `ed4ddbf` with the original and patched guests. We did no board runs.

| Output and guest | Guest SHA-256 prefix | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late |
|---|---|---:|---:|---:|---:|---:|---:|
| Headless, original | `6b784b46ce7b` | 59.94 | 16.682 | 24.403 | 27.561 | 33.172 (4,054) | 26 |
| Headless, patched | `b335b502ff21` | **63.08** | 15.853 | 23.602 | 26.700 | 32.540 (4,054) | **16** |
| LCD, [original](arty.md#replay-and-timing-in-simulation) | `11bf401ee8eb` | 42.57 | 23.492 | 25.079 | 28.315 | 35.046 (2) | 45 |
| LCD, patched | `e129e2fe7328` | **42.69** | 23.423 | 24.353 | 27.570 | 34.211 (2) | **28** |

Headless UART clocks fell from 5,448,799,803 to 5,178,088,823 (4.97%) and retired instructions from 2,089,883,529 to 1,968,663,379 (5.80%). The original LCD row is the archived run. The patched LCD run took 7,650,388,890 clocks between SPI completions and retired 1,970,070,161 instructions. The SPI link still limits its average rate.

The native reference keeps redrawing every number, so the digests check the patch independently. The CPU-only guest shares it and is now `266b61bed4b4`. NuttX play uses the same patched source.

## Why keep TP1

The separate TP2 simulation packed vertical writes using banked SRAM. With the original headless guest at 25 MHz, it cut engine SRAM grants from 550,786,710 to 405,381,701 (26.4%). It still needed one texture read per pixel. This tree excludes the experimental TP2 RTL.

| Fixed guest in simulation | TP1 FPS | TP2 FPS | TP1 late | TP2 late |
|---|---:|---:|---:|---:|
| Main, headless | 51.95 | 52.75 | 299 | 281 |
| Main, LCD | 41.11 | 41.21 | 362 | 339 |
| Staging changes only, headless | 55.13 | 56.04 | 158 | 147 |

The staging row measured guest `d30a9e2524ec` before the fuzz and wall changes. Both engines missed 18 deadlines in frames 4,001–4,100 with that guest. On main TP1 was busy for 25.74% of headless graphics clocks and 18.10% during late intervals. In those late intervals the CPU spent just 4.17% of its clocks waiting for FIFO space or polling a busy fence. Faster writes saved little time where the demo was slowest. We kept the linear 320 × 200 framebuffer and focused on CPU work.

## Guest and hardware identity

The [guest regression](../../tests/firmware/check_arty_guests.cmake) pins the unpadded binaries. The CPU-only guest also changed to `4e5c0ca15910` because it shares the copy and fill code. The CPU-only and headless TP1 guests passed all 5,026 interpreter checks and the raw checkpoints at frames 1, 40 and 5,026. The separate LCD pin test verified the first three frame digests and all 57,600 first-frame pixels.

Firmware and RTL now read the same setup queue depth of eight. Both [synthesized netlists](arty-frame-counters.md#placement-with-counter-snapshots) matched the corresponding main files byte for byte.

| Target | SHA-256 of `netlist.json` on both revisions |
|---|---|
| `arty-game-synth` | `1d8c0bbf332109c8e8ba8a47bf21b7a61f3404e30a4beb57cd9c1fe9e1d4b100` |
| `arty-lcd-synth` | `3eec65414e642cc4664cc66c302df73467d4db996bd2c69cb19f798826b11395` |

With the observer disabled, each 256-frame opening reproduced its profiled frame trace byte for byte. Both profiles also matched the first 256 rows of their respective full replays, including counters.

## Reproduce

With the [DEMO1 inputs](../architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation) and default preset, run the same full replay on each revision. On `b14f5aa` replace `profile-` with `benchmark-` in both target names. Save the two baseline `frames.csv` files before comparing revisions.

```sh
cmake --build --preset default --target check-arty-demo1-firmware
cmake --build --preset default --target profile-arty-demo1-tp1-full
cmake --build --preset default --target profile-arty-lcd-demo1-full
```

Each [profile](../architecture/arty-a7-demo1.md#profile-tp1-in-simulation) writes `frames.csv` and `metrics.csv` under `build/targets/<target>/`. Compare the same frame numbers and output mode. For LCD, use `spi_clocks` for cadence and `uart_clocks` for CPU accounting. The 256-frame opening alone misses the slow scenes.
