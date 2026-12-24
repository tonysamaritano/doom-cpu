# Branch prediction on the Arty A7-100T

**The game images use 64 entries.** At 65 MHz the change reduced mean frame time in simulation by 9.22% headless and 3.62% with LCD output. The 256-entry predictor saved another 0.29 ms headless and 0.12 ms on LCD in simulation. It needed one more RAMB36 per image and missed 65 MHz on all four headless placements. The core knob defaults to zero.

The [Arty runs](arty.md#tp1-branch-prediction-at-daac590) measured 52.06 FPS headless and 41.15 FPS with LCD output. Both verification passes matched all 5,026 native frame digests.

## Full DEMO1 simulation

Each replay checked all 5,026 native digests. The final parallel target check and the earlier decode sum produced byte-identical per-frame CSVs at both sizes for each output. The 64-entry short runs reproduced the first 256 records exactly. Measurements exclude startup and frame 1. UART clocks and retired instructions determine CPI. Headless frame times come from UART markers. LCD frame times come from SPI completions. A late interval exceeds 1/35 second. The intervals for frames 4,001–4,100 come from the same continuous run.

| Output | Entries | UART clocks | Retired | CPI | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late / 5,025 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Headless | 0 | 6,929,952,629 | 2,491,722,126 | 2.781190 | 47.13 | 21.217 | 32.197 | 36.233 | 42.934 (4,054) | 696 |
| Headless | 64 | 6,290,748,009 | 2,501,474,213 | 2.514816 | 51.92 | 19.260 | 29.104 | 32.940 | 38.258 (4,054) | 295 |
| Headless | 256 | 6,195,557,232 | 2,501,607,458 | 2.476630 | 52.72 | 18.968 | 28.634 | 32.331 | 37.644 (4,054) | 255 |
| LCD | 0 | 8,242,825,140 | 2,492,826,911 | 3.306618 | 39.63 | 25.236 | 32.909 | 36.925 | 43.585 (4,054) | 810 |
| LCD | 64 | 7,944,263,516 | 2,502,814,423 | 3.174132 | 41.11 | 24.322 | 29.841 | 33.689 | 38.932 (4,054) | 363 |
| LCD | 256 | 7,904,152,661 | 2,502,939,803 | 3.157948 | 41.32 | 24.199 | 29.319 | 33.009 | 38.298 (4,054) | 306 |

### Late scene in simulation

| Output | Entries | UART clocks | Retired | CPI | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late / 100 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Headless | 0 | 179,911,204 | 65,751,849 | 2.736215 | 36.13 | 27.679 | 36.451 | 37.316 | 42.934 (4,054) | 57 |
| Headless | 64 | 160,628,775 | 65,958,030 | 2.435318 | 40.47 | 24.712 | 32.322 | 33.427 | 38.258 (4,054) | 30 |
| Headless | 256 | 157,639,674 | 65,972,263 | 2.389484 | 41.23 | 24.252 | 31.715 | 32.694 | 37.644 (4,054) | 28 |
| LCD | 0 | 194,192,948 | 65,767,870 | 2.952702 | 33.47 | 29.876 | 37.118 | 37.985 | 43.585 (4,054) | 59 |
| LCD | 64 | 177,454,064 | 65,974,735 | 2.689728 | 36.63 | 27.301 | 32.982 | 34.133 | 38.932 (4,054) | 34 |
| LCD | 256 | 175,121,874 | 65,986,232 | 2.653915 | 37.12 | 26.942 | 32.377 | 33.387 | 38.298 (4,054) | 30 |

At 64 entries all 5,025 headless intervals improved. LCD had 575 slower intervals, with no new deadline misses. The full LCD runs took 8,242,825,141, 7,944,263,517 and 7,904,152,662 clocks between SPI completions at 0, 64 and 256 entries. Frame 4,054 still exceeded the budget by 9.69 ms headless and 10.36 ms on LCD with the selected predictor.

To reproduce the simulation, set `ARTY_GAME_CPU` in [ArtyGameMap.cmake](../../cmake/designs/ArtyGameMap.cmake) to `rd32imd-arty-ddr`, `rd32imd-arty-ddr-btb64` or `rd32imd-arty-ddr-btb256`. Run the [two full benchmarks](../architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation). The core profile controls both the model and synthesis.

### Why more instructions retired

The 64-entry headless run saved 639,204,620 clocks while retiring 9,752,087 additional instructions. A Verilator trace compared the same guest marker stores at the start and end of every interval. Both runs retired 2,461,039,185 instructions outside polling loops between those stores. Each interval matched the non-polling PC fingerprints and the invocation count at every polling site.

| Source of extra retirements | Instructions |
|---|---:|
| Repeated TP1 polls | 8,772,048 |
| Repeated UART polls | 979,701 |
| Sampling at UART delivery, 3,835 clocks after each marker store | 338 |
| Unexplained difference | 0 |

The faster CPU checked TP1 more often before work finished. The plane routine alone accounted for 6,984,123 additional polling instructions. The trace covers headless execution only.

## Predictor design

The [optional predictor](../architecture/rd32imd-core.md#optional-branch-target-buffer) looks ahead one sequential instruction. A full tag selects one aligned target and one direction bit. Conditional branches and direct jumps update the table at retirement. Direct jumps also steer fetch on a table miss. Indirect jumps and returns use normal resolution.

The benchmark used the [aligned plane guests](arty-games.md#aligned-plane-edges). Their SHA-256 prefixes stayed at `5be3c6612a6b` for headless and `4580dd4efc71` for LCD. The native digests stayed at `45559a1c5a3e`. The boot image, caches, ISA and clocks were unchanged.

### Opening scene and training policy

The separate 40-frame headless simulation measures 39 UART intervals. Every run matched all 40 digests. The last four rows test alternative training rules in simulation only.

| Entries | Allocation | Direction | CPU clocks | Retired | CPI | Mean ms at 65 MHz |
|---:|---|---|---:|---:|---:|---:|
| 0 | None | Backward | 38,350,517 | 13,333,124 | 2.876334 | 15.128 |
| 64 | Every direct transfer | Last outcome | 35,085,149 | 13,424,625 | 2.613492 | 13.840 |
| 256 | Every direct transfer | Last outcome | 34,504,155 | 13,424,895 | 2.570162 | 13.611 |
| 64 | Hit or taken | Last outcome | 35,180,481 | 13,424,534 | 2.620611 | 13.878 |
| 64 | Hit or taken | Two-bit saturating | 35,098,099 | 13,424,703 | 2.614441 | 13.845 |
| 256 | Hit or taken | Last outcome | 34,754,548 | 13,424,805 | 2.588831 | 13.710 |
| 256 | Hit or taken | Two-bit saturating | 34,648,463 | 13,424,928 | 2.580905 | 13.668 |

The 64-entry table saved 8.51% of clocks. The 256-entry table saved 10.03%. At fixed cycle counts the corresponding break-even CPU rates are 59.47 and 58.48 MHz against the 65 MHz baseline. This calculation describes the opening scene only. Changing a physical clock would also change peripheral stalls. All routes still had to meet 65 MHz.

Allocating only on a hit or a taken transfer increased the number of conditional direction mistakes from 197,248 to 235,198 at 64 entries. A two-bit counter initialized weakly taken on allocation reduced that to 222,079. At 256 entries the corresponding counts were 134,582, 179,609 and 162,417. The simplest policy won at both sizes.

The faster core retires more instructions in polling loops. A separate 64-entry headless trace accounted for the 91,501 additional retirements in this opening. Repeated TP1 polls added 83,562 instructions and UART polls added 7,602. The remaining 337 came from the delay between each guest marker store and UART delivery. At the stores, all 13,026,655 retirement PCs matched after collapsing repeated polls.

## FPGA timing

The board selects seed 3 headless and seed 2 on LCD for the 64-entry parallel check. Headless has just 1.74 MHz of CPU margin on its only passing seed. With the larger table, even the best headless route fell short at 62.25 MHz. Both sizes passed at least one LCD placement.

Each entry gives CPU / DDR controller / graphics MHz after routing. **Bold** marks a pass at 65 / 83⅓ / 25 MHz including the I/O, crossing and bitstream checks. A dash means the early experiment ended before that seed. Medians include timing misses. Netlist sizes count Yosys LUT1–6, FD flip-flops, DSP48E1 and block RAM cells. Each seed within a row used the same netlist and constraints.

* The EX check put target validation on the fetch consumption path. We rejected it after two early placements.
* The decode sum registered the correction before EX. The critical path ended in that logic on the first three 64-entry headless placements.
* The parallel check verifies the carry into each bit against its neighbor without a full carry chain in the comparison. The ordinary addition still supplies the actual target. WB uses the prediction bit validated by decode.
* The BTB-off control was synthesized alongside the decode sum experiment with the table disabled. Its placement results apply only to the listed netlists. The default core was also compared with `351dbd7` in Yosys. For the same register state and inputs, all 175 output bits and 2,315 next-state bits agreed.

| Design, entries, image | Seed 1 | Seed 2 | Seed 3 | Seed 4 | Median CPU MHz | Pass |
|---|---|---|---|---|---:|---:|
| EX check, 64, headless | 60.672 / 96.025 / 39.903 | — | — | 59.116 / 86.693 / 35.921 | 59.894 | 0 / 2 |
| BTB off, 0, headless | **68.060 / 88.968 / 40.342** | **68.315 / 96.256 / 37.241** | **66.667 / 91.625 / 35.779** | 61.278 / 92.183 / 36.349 | 67.363 | 3 / 4 |
| BTB off, 0, LCD | **66.622 / 92.047 / 39.855** | **72.987 / 95.420 / 38.671** | 64.855 / 95.611 / 36.591 | **67.078 / 92.618 / 38.082** | 66.850 | 3 / 4 |
| Decode sum, 64, headless | 53.940 / 90.440 / 38.165 | 63.359 / 83.900 / 37.442 | 58.524 / 96.759 / 41.130 | 55.953 / 89.174 / 39.947 | 57.239 | 0 / 4 |
| Decode sum, 64, LCD | 59.495 / 105.363 / 36.919 | 61.128 / 77.924 / 36.212 | 59.759 / 95.712 / 40.292 | 57.491 / 80.244 / 40.461 | 59.627 | 0 / 4 |
| Decode sum, 256, headless | 56.728 / 88.747 / 40.535 | 55.175 / 97.437 / 41.603 | 61.395 / 91.878 / 39.099 | 44.496 / 84.638 / 36.921 | 55.952 | 0 / 4 |
| Decode sum, 256, LCD | 60.835 / 95.896 / 36.186 | 60.412 / 95.804 / 42.096 | 61.275 / 95.057 / 36.881 | 61.323 / 86.051 / 37.258 | 61.055 | 0 / 4 |
| Parallel check, 64, headless | 52.579 / 93.994 / 43.446 | 56.208 / 91.651 / 44.994 | **66.738 / 92.670 / 44.260** | 61.459 / 95.896 / 41.348 | 58.834 | 1 / 4 |
| Parallel check, 64, LCD | 60.998 / 95.229 / 36.562 | **70.922 / 102.849 / 37.806** | **67.363 / 88.433 / 39.760** | 57.687 / 93.110 / 39.177 | 64.180 | 2 / 4 |
| Parallel check, 256, headless | 59.952 / 96.768 / 38.891 | 62.251 / 94.411 / 41.668 | 56.805 / 97.714 / 39.626 | 57.600 / 95.584 / 40.627 | 58.776 | 0 / 4 |
| Parallel check, 256, LCD | 61.050 / 83.942 / 35.581 | 62.441 / 100.776 / 40.003 | **66.085 / 92.868 / 42.823** | 62.913 / 89.759 / 36.937 | 62.677 | 1 / 4 |

### Synthesized area

| Design, entries, image | Netlist SHA-256 prefix | LUTs | FFs | DSP | RAMB36 / RAMB18 |
|---|---|---:|---:|---:|---:|
| EX check, 64, headless | `07f35e946d7e` | 13,294 | 7,966 | 8 | 100 / 18 |
| BTB off, 0, headless | `71ebb5e5c756` | 13,037 | 7,806 | 8 | 100 / 18 |
| BTB off, 0, LCD | `d08d3f1d251e` | 13,383 | 8,043 | 8 | 116 / 20 |
| Decode sum, 64, headless | `a0d28b15dfb8` | 13,287 | 7,966 | 8 | 100 / 18 |
| Decode sum, 64, LCD | `45ec04a5a080` | 13,530 | 8,203 | 8 | 116 / 20 |
| Decode sum, 256, headless | `befc1b3ac913` | 13,558 | 8,103 | 8 | 101 / 18 |
| Decode sum, 256, LCD | `179452add8de` | 13,849 | 8,340 | 8 | 117 / 20 |
| Parallel check, 64, headless | `43e4ea8dc408` | 13,349 | 7,962 | 8 | 100 / 18 |
| Parallel check, 64, LCD | `5b8c8cda4c80` | 13,585 | 8,199 | 8 | 116 / 20 |
| Parallel check, 256, headless | `6d5752da157d` | 13,631 | 8,099 | 8 | 101 / 18 |
| Parallel check, 256, LCD | `8b6152333736` | 13,915 | 8,336 | 8 | 117 / 20 |

## Verification and reset

The [core and fetch checks](../architecture/rd32imd-core.md#how-to-check-the-boundary) cover a wrong target, a wrong direction, an old entry on a different instruction, an interrupt coincident with a repair, and a younger store that must never issue. The one-edge composition check uses the actual fetch and interrupt inputs. Pipeline induction then lets the predictor supply arbitrary metadata. Separate fault injections produced SAT counterexamples for 22 controller or wiring errors, eight fetch errors and three address-decode errors.

Several critical paths started at CPU reset release. An experiment that registered the combined run signal delayed the stop on calibration loss. The simulated reset sequence counted 270 false DDR completions in 5,252 interruptions. Clearing the second synchronizer stage while `cpu_run[2]` was low preserved the original sequence and had zero false completions. The selected images keep the original reset circuit. Neither reset experiment was routed or tested on hardware.
