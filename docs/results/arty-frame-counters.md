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

## How to check the counters

* `check-rtl-ci` includes the [counter proof](../../tests/rtl/arty_perf/arty_perf_properties.svh). It checks a transition from arbitrary 32-bit values, including wraparound, start, reset and simultaneous reads and increments. Nine local fault injections each produced a counterexample.
* `check-arty-ci` exercises snapshots in the [address map test](../../tests/firmware/arty_map.S). ROM-only execution leaves the counters at zero. After DDR retirement, a repeated nonzero word stays stable and a new word zero read advances the snapshot. Stores still fault.
* `check-arty-e1m1-game` reads the eight words twice through the guest. `benchmark-arty-demo1-tp1` checks every returned interval against independently timed UART markers. `check-host` covers the [binary protocol](../../tests/physical/check_demo1.py), 32-bit wrap, percentile ranks, invalid replies and the exact 35 Hz boundary.
