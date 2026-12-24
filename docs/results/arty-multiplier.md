# Pipelined multiplication on the Arty A7-100T

**Keep the 64-entry predictor and iterative Booth multiplier.** With the same predictor, `pipelined-final` saved 5.25% of headless frame time and 1.44% with LCD output in simulation. All four headless placements missed 65 MHz. The multiplier alone met timing on both images but ran DEMO1 more slowly in simulation than the selected predictor alone. Neither experimental profile was run on the board.

The measurements here use the original reset logic at `e1ff9ad`. The [timing follow-up](arty-timing-margin.md) repeats the eight placements with prediction after separating pipeline capacity from reset.

## Full DEMO1 simulation

Each full Verilator replay checked all 5,026 native digests. For each profile the short replay matched the first 256 records of the full replay byte for byte. The firmware remained identical across profiles. SHA-256 prefixes are `5be3c6612a6b` for headless, `4580dd4efc71` for LCD and `45559a1c5a3e` for the native digest stream.

All rates below assume 65 MHz, including configurations that missed timing. CPI uses UART clocks and retired instructions. Frame times use UART markers headless and SPI completions on LCD. A late interval exceeds 1/35 second. The full run measures 5,025 intervals from the end of frame 1 through frame 5,026.

| Output | Entries | Multiplier | UART clocks | Retired | CPI | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Headless | 0 | `booth4` | 6,929,952,629 | 2,491,722,126 | 2.781190 | 47.13 | 21.217 | 32.197 | 36.233 | 42.934 (4,054) | 696 |
| Headless | 0 | `pipelined-final` | 6,596,068,209 | 2,491,868,007 | 2.647038 | 49.52 | 20.195 | 30.593 | 34.503 | 40.398 (4,054) | 478 |
| Headless | 64 | `booth4` | 6,290,748,009 | 2,501,474,213 | 2.514816 | 51.92 | 19.260 | 29.104 | 32.940 | 38.258 (4,054) | 295 |
| Headless | 64 | `pipelined-final` | 5,960,415,344 | 2,501,678,478 | 2.382567 | 54.80 | 18.248 | 27.538 | 30.925 | 35.766 (4,054) | 178 |
| LCD | 0 | `booth4` | 8,242,825,140 | 2,492,826,911 | 3.306618 | 39.63 | 25.236 | 32.909 | 36.925 | 43.585 (4,054) | 810 |
| LCD | 0 | `pipelined-final` | 8,077,302,430 | 2,492,972,615 | 3.240029 | 40.44 | 24.730 | 31.242 | 35.209 | 41.049 (4,054) | 574 |
| LCD | 64 | `booth4` | 7,944,263,516 | 2,502,814,423 | 3.174132 | 41.11 | 24.322 | 29.841 | 33.689 | 38.932 (4,054) | 363 |
| LCD | 64 | `pipelined-final` | 7,829,502,080 | 2,503,018,460 | 3.128024 | 41.72 | 23.971 | 28.252 | 31.652 | 37.143 (2) | 225 |

With prediction enabled the pipelined multiplier shortened every headless interval. On LCD, 956 intervals grew by one clock. The combined design missed 117 fewer deadlines headless and 138 fewer on LCD than the selected core, with no new misses. Its slowest LCD interval moved from frame 4,054 to frame 2. In the late scene, frame 4,054 still took 36.442 ms with LCD output, well over the 28.57 ms budget.

### Frames 4,001–4,100 in the same replays

| Output | Entries | Multiplier | UART clocks | Retired | CPI | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Headless | 0 | `booth4` | 179,911,204 | 65,751,849 | 2.736215 | 36.13 | 27.679 | 36.451 | 37.316 | 42.934 (4,054) | 57 |
| Headless | 0 | `pipelined-final` | 171,839,013 | 65,760,054 | 2.613122 | 37.83 | 26.437 | 34.784 | 35.529 | 40.398 (4,054) | 51 |
| Headless | 64 | `booth4` | 160,628,775 | 65,958,030 | 2.435318 | 40.47 | 24.712 | 32.322 | 33.427 | 38.258 (4,054) | 30 |
| Headless | 64 | `pipelined-final` | 152,725,445 | 65,973,553 | 2.314950 | 42.56 | 23.496 | 30.792 | 31.661 | 35.766 (4,054) | 21 |
| LCD | 0 | `booth4` | 194,192,948 | 65,767,870 | 2.952702 | 33.47 | 29.876 | 37.118 | 37.985 | 43.585 (4,054) | 59 |
| LCD | 0 | `pipelined-final` | 186,923,890 | 65,776,008 | 2.841825 | 34.77 | 28.758 | 35.452 | 36.199 | 41.049 (4,054) | 56 |
| LCD | 64 | `booth4` | 177,454,064 | 65,974,735 | 2.689728 | 36.63 | 27.301 | 32.982 | 34.133 | 38.932 (4,054) | 34 |
| LCD | 64 | `pipelined-final` | 171,240,039 | 65,990,356 | 2.594925 | 37.96 | 26.345 | 31.451 | 32.367 | 36.442 (4,054) | 27 |

### Why the instruction count changed

With prediction enabled, the pipelined multiplier saved 330,332,665 headless clocks and retired 204,265 extra instructions. An independent simulation trace matched both original headless CSVs. Between the guest's frame marker stores, each trace recorded 2,461,039,185 retirements outside polling loops. Each of the 5,025 intervals matched both the non-polling PC fingerprints and the invocation counts at every poll site.

The faster CPU made 68,095 additional trips around three-instruction TP1 polling loops. This added 204,285 instructions. Repeated UART polls were unchanged. Sampling at UART delivery instead of the guest marker stores accounted for the remaining −20 instructions. The trace covers the headless pair with prediction enabled only.

For the separate 40-frame request, frames 2–40 took 36,851,080 clocks and 13,333,483 retirements with the pipelined multiplier alone. Adding prediction reduced this to 33,613,211 clocks with 13,425,070 retirements. The latter run retired 445 more instructions than the [selected profile](arty-branch-prediction.md#opening-scene-and-training-policy), from 465 extra TP1 poll instructions and the same −20 sampling difference.

## Why the board keeps the iterative multiplier

The existing [pipelined multiplier](../../rtl/cores/risc_doom/risc_doom_muldiv.v) reduces 17 radix-4 Booth rows and a correction row to two 64-bit values in EX. A pipeline register holds both values for the final addition in MEM. The [core](../../rtl/cores/risc_doom/risc_doom_core.v) asserts `multiply_advance` when a live multiply advances out of EX. This enable must preserve the older product if the pipeline stalls.

On **all four headless routes with prediction**, the longest CPU path ran from a reset or calibration register through `running`, LSU acceptance, MEM and EX readiness to the product register enable. On the fastest of those routes (seed 3) wiring accounted for 14.16 ns of 16.61 ns. The 65 MHz period is 15.38 ns. The arithmetic itself was outside this path.

At the measured cycle counts the combination would need 61.59 MHz to match the selected headless build at 65 MHz. Even its best route reached only 60.20 MHz. This comparison assumes fixed cycle counts. All placements were checked against the original clock requirements.

### Placement results

Each cell gives CPU / DDR controller / graphics MHz. **Bold** marks a pass at 65 / 83⅓ / 25 MHz including I/O, crossings and decoded configuration frames. Medians include misses. Without prediction the LCD seed 4 miss came from the DDR controller. Adding the multiplier to the [selected predictor](arty-branch-prediction.md#fpga-timing) reduced median CPU frequency from 58.834 to 55.760 MHz headless and from 64.180 to 58.130 MHz with LCD output.

| BTB entries, output | Seed 1 | Seed 2 | Seed 3 | Seed 4 | Median CPU MHz | Pass |
|---|---|---|---|---|---:|---:|
| 0, headless | 60.281 / 88.936 / 35.369 | **68.297 / 90.050 / 35.689** | **65.334 / 90.835 / 35.165** | 60.503 / 87.951 / 35.025 | 62.919 | 2 / 4 |
| 0, LCD | **66.596 / 91.794 / 37.809** | **69.901 / 93.941 / 39.665** | **68.199 / 92.183 / 36.841** | 67.797 / 78.425 / 42.915 | 67.998 | 3 / 4 |
| 64, headless | 53.591 / 93.563 / 39.928 | 55.651 / 95.066 / 37.621 | 60.197 / 102.522 / 39.516 | 55.869 / 90.686 / 37.333 | 55.760 | 0 / 4 |
| 64, LCD | 41.118 / 86.843 / 34.819 | **65.937 / 85.434 / 37.560** | 53.277 / 99.049 / 38.123 | 62.984 / 98.030 / 38.692 | 58.130 | 1 / 4 |

### Synthesized area

With the 64-entry predictor, the pipelined multiplier added 1,682 LUTs headless and 1,799 on LCD. Both images added 118 flip-flops and used the same DSP and RAM counts as before. Counts cover Yosys LUT1–6, FD flip-flops, DSP48E1 and block RAM cells.

| BTB entries, output | Netlist SHA-256 prefix | LUTs | FFs | DSP | RAMB36 / RAMB18 |
|---|---|---:|---:|---:|---:|
| 0, headless | `972ddbdc1753` | 14,717 | 7,924 | 8 | 100 / 18 |
| 0, LCD | `94b85de52ce9` | 15,027 | 8,161 | 8 | 116 / 20 |
| 64, headless | `4d5f8de15f87` | 15,031 | 8,080 | 8 | 100 / 18 |
| 64, LCD | `6cf536325028` | 15,384 | 8,317 | 8 | 116 / 20 |

## Reproduction

Select the [core profile](../../cmake/designs/RiscDoomCore.cmake) with `ARTY_GAME_CPU` in [ArtyGameMap.cmake](../../cmake/designs/ArtyGameMap.cmake). The two experimental profiles append `-pipelined-final` to `rd32imd-arty-ddr` and `rd32imd-arty-ddr-btb64`. Only the multiplier changes within each pair. The divider remains iterative radix-2.

Run the [full TP1 simulation targets](../architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation) for both outputs. For the placement comparison, set each game image's `SEED` in [CMakeLists.txt](../../CMakeLists.txt) to 1 through 4, reconfigure and build `arty-a7-100t-game` and `arty-a7-100t-lcd`. Check that every seed in a row uses the same netlist hash. The results above used isolated output directories with the generated synthesis, route and verification commands.
