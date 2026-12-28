# Measuring Arty frame intervals

The [performance counters](../architecture/arty-a7-e1m1.md) now keep running after a read. Timed headless TP1 playback records one clock sample per UART marker. The host [retrieves the samples](../architecture/arty-a7-demo1.md#uart-playback-protocol) after playback. This gives a distribution of CPU frame intervals without putting host acknowledgements in the loop. LCD scanout is asynchronous, so the LCD guest retains the original timing protocol.

## What the measurement costs

The 40-frame headless simulation below used the same revised RTL, 64 branch targets, iterative Booth multiplication and 65 MHz for every row. The run requested exactly 40 frames and measured frames 2–40. All 40 native digests matched for each guest.

| Guest | SHA-256 prefix | Clocks | Retired |
|---|---|---:|---:|
| Previous guest | `5be3c6612a6b` | 35,085,149 | 13,424,625 |
| New layout, sample bypassed | `7cfbca3a9627` | 35,042,473 | 13,424,413 |
| New guest with samples | `7cdcdd1c6466` | 35,042,727 | 13,424,534 |

**Sampling cost 254 clocks across 39 intervals** relative to a local control that changed one branch to skip the sample while keeping code and data addresses fixed. The guest performs one counter read and one DDR store while the UART shifts each marker. In the instrumented run the interval between guest samples and the interval between UART stop bits differed by at most one clock.

The new binary also changes memory layout. It moves 695 code symbols by 436 bytes and 664 BSS symbols by 20,104 bytes to accommodate the frame log. Compared with the previous guest it had 2,581 fewer data misses and 345 more instruction misses in the measured window. The overall saving of 42,422 clocks includes these layout effects. The control isolates only the extra work of sampling.

A retirement trace reconciled the change of −91 instructions. The marker code added 351, UART polling removed 693, TP1 polling added 246 and the change in sampling at UART delivery added five. The remaining 13,025,578 retired PCs matched after accounting for relocation.

The shared readback routine now saves the first clock value and reads the other seven snapshot words without resampling. This also changes the LCD guest from `4580dd4efc71` to `c48825023700` and the E1M1 TP1 guest from `8eb87a40d8a2` to `baedfac59227`. The native DEMO1 digest stream remains `45559a1c5a3e`.

## Full TP1 simulation

Each Verilator run checked all 5,026 native digests. Both short runs reproduced the first 256 records of the matching full request. The [simulation protocol](../architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation) measures 5,025 intervals at 65 MHz. CPI uses UART markers for both images. The LCD distribution uses SPI completions.

| Output | UART clocks | Retired | CPI | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Headless | 6,287,535,200 | 2,501,447,864 | 2.513558 | 51.95 | 19.250 | 29.178 | 33.032 | 38.215 (4,054) | 299 |
| LCD | 7,944,243,265 | 2,502,845,466 | 3.174085 | 41.11 | 24.322 | 29.842 | 33.686 | 38.940 (4,054) | 362 |

The headless guest and the UART observer measured every interval within 16 clocks of each other. Compared with the [previous binaries](arty-timing-margin.md#tp1-simulation-at-65-mhz), the new headless guest saved 3,212,809 clocks and retired 26,349 fewer instructions. The LCD guest saved 20,251 clocks and retired 31,043 more instructions. Neither image changes the native frames. The binary layout and polling counts can change between builds even when the rendering work is identical.

## Placement with counter snapshots

**Keep the 64-entry predictor and `booth4`.** On the final counter RTL, each image had two passing seeds with the iterative multiplier. Seed 1 gave the highest passing CPU frequency for both. The tests still require CPU 65, DDR controller 83⅓ and graphics 25 MHz. For a multiplier change, the selection rule also required at least 1.5 MHz of CPU margin on a passing seed for each image.

The pipelined multiplier passed **1/4, 1/4 and 0/4** headless placements across the [previous reset change](arty-timing-margin.md), the early snapshot implementation and the final snapshot RTL. The 73.046 MHz result at `c8b8a48` was one favorable placement. It did not establish repeatable timing margin. The best pipelined headless route now reaches 59.884 MHz. The four longest CPU paths all end at the decode PC enable. Two start at fetch state and two start at WB and pass through MEM and EX readiness. Even on the best route, wiring accounts for 14.67 ns of 16.70 ns.

The iterative headless median moved from 66.425 MHz at `c8b8a48` to 63.842 MHz, and the passing count fell from three to two. Four seeds cannot separate the effect of the RTL change from placement variability.

The next timing investigation should start at `fetch.consume` and the `d_pc` clock enable. Six of the eight longest CPU paths with the iterative multiplier pass through that decision and end at this enable, including the selected headless route. Five of eight do so with the pipelined multiplier. The counter change leaves fetch logic unchanged.

The two early rows used a seven-word snapshot bank with word zero bypassed. Yosys warned that the variable index could select an undriven entry at zero. Those placements are included for completeness and excluded from selection. The final design snapshots all eight words and registers the requested index. Each cell gives CPU / DDR controller / graphics MHz. **Bold** marks a pass including DDR I/O, crossings and decoded configuration frames. Medians include all four seeds.

| Multiplier, image | Seed 1 | Seed 2 | Seed 3 | Seed 4 | Median CPU MHz | Pass |
|---|---|---|---|---|---:|---:|
| Pipelined, early RTL, headless | 61.767 / 94.527 / 38.397 | **68.871 / 94.349 / 43.268** | 64.033 / 83.829 / 44.121 | 60.801 / 95.247 / 41.501 | 62.900 | 1 / 4 |
| Pipelined, early RTL, LCD | **65.117 / 83.605 / 36.606** | **66.966 / 95.685 / 41.599** | 64.168 / 92.225 / 41.838 | 62.629 / 94.447 / 41.181 | 64.643 | 2 / 4 |
| Booth, headless | **69.104 / 96.525 / 44.667** | **65.304 / 96.404 / 40.629** | 62.379 / 98.941 / 40.415 | 60.838 / 91.979 / 39.220 | 63.842 | 2 / 4 |
| Booth, LCD | **68.733 / 88.984 / 37.273** | 64.479 / 87.935 / 40.695 | 61.935 / 94.118 / 41.887 | **67.632 / 91.575 / 43.702** | 66.055 | 2 / 4 |
| Pipelined, headless | 59.112 / 86.798 / 45.255 | 53.059 / 97.924 / 37.559 | 59.884 / 92.601 / 37.968 | 56.202 / 90.686 / 37.844 | 57.657 | 0 / 4 |
| Pipelined, LCD | **66.604 / 87.382 / 40.611** | 59.952 / 94.065 / 37.495 | 58.541 / 89.079 / 41.169 | 64.587 / 97.362 / 40.629 | 62.270 | 1 / 4 |

| Multiplier, image | Netlist SHA-256 prefix | LUTs | FFs | DSP | RAMB36 / RAMB18 |
|---|---|---:|---:|---:|---:|
| Pipelined, early RTL, headless | `44a2f1449af3` | 14,974 | 8,303 | 8 | 100 / 18 |
| Pipelined, early RTL, LCD | `7e3c7d078372` | 15,346 | 8,540 | 8 | 116 / 20 |
| Booth, headless | `1d8c0bbf3321` | 13,361 | 8,188 | 8 | 100 / 18 |
| Booth, LCD | `3eec65414e64` | 13,684 | 8,425 | 8 | 116 / 20 |
| Pipelined, headless | `e4f0d331ad0c` | 15,000 | 8,306 | 8 | 100 / 18 |
| Pipelined, LCD | `a44277f2eaac` | 15,396 | 8,543 | 8 | 116 / 20 |

Counts cover LUT1–6, FD flip-flops, DSP48E1 and block RAM cells. Relative to the [prior iterative design](arty-timing-margin.md#area), the counters added 226 flip-flops to each image. Net LUT count changed by −20 headless and +91 on LCD. DSP and block RAM usage stayed constant. The [placement procedure](arty-multiplier.md#reproduction) is unchanged.

## How to check the counters

* `check-rtl-ci` includes the [counter proof](../../tests/rtl/arty_perf/perf_counters_properties.svh). It checks a transition from arbitrary 32-bit values, including wraparound, start, reset and simultaneous reads and increments. Nine local fault injections each produced a counterexample.
* `check-arty-ci` exercises snapshots in the [address map test](../../tests/firmware/arty_map.S). ROM-only execution leaves the counters at zero. After DDR retirement, a repeated nonzero word stays stable and a new word zero read advances the snapshot. Stores still fault.
* `check-arty-e1m1-game` reads the eight words twice through the guest. `benchmark-arty-demo1-tp1` checks every returned interval against independently timed UART markers. `check-host` covers the [binary protocol](../../tests/physical/check_demo1.py), 32-bit wrap, percentile ranks, invalid replies and the exact 35 Hz boundary.
