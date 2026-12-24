# Arty A7-100T frame time

**The selected design reduced mean frame time by 14.0% headless and 6.4% with LCD output in simulation.** The [board runs](arty.md) went from 44.77 to 52.08 FPS headless and from 38.54 to 41.15 FPS with LCD output, measured by the host. The FPGA’s own headless counter measured 52.075 FPS. **293 of 5,025 intervals still missed the 35 Hz deadline.** Frame 4,054 took 38.124 ms on the board.

[Board receipts](arty.md) · [Bring-up tests](arty-bringup.md) · [Game and memory history](arty-games.md) · [Branch prediction](arty-branch-prediction.md) · [Multiplier](arty-multiplier.md) · [Timing margin](arty-timing-margin.md) · [Frame counters](arty-frame-counters.md) · [Compiler timing](arty-compiler-timing.md)

## Full TP1 simulation and FPGA placement

The [Verilator benchmark](../architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation) runs Doom v1.9 shareware DEMO1 on the cached [Arty SoC](../architecture/arty-a7-soc.md). Every reported run matched all 5,026 native digests (`45559a1c5a3e`). The baseline at `6a92a0d` used guests `3efa1d4a696b` and `2c0ab7596dba` (headless and LCD, SHA-256 prefixes). The input revisions are DoomGeneric `e257a095` and LLVM `c11305f`. Measurement commits in these notes identify the original local revisions before replay onto main.

* CPU clocks, retired instructions and CPI use UART markers for frames 2–5,026. Frame times in milliseconds and FPS use UART markers headless and SPI completions on LCD. Percentiles use nearest ranks. Late means over 1/35 second.
* Pass counts use seeds 1–4 and require 65 MHz CPU, 83⅓ MHz DDR controller and 25 MHz graphics plus I/O, crossing and configuration checks. Simulation assumes those clocks even for rejected designs. Area counts synthesized LUT1–6 and FD flip-flops.
* All images use eight DSPs. Headless uses 100 RAMB36 and 18 RAMB18. LCD uses 116 and 20. A 256-entry predictor adds one RAMB36 to either image. Compiler trials used the selected RTL without new routes.

| Step | Output | CPU clocks | Retired | CPI | FPS | Mean | p95 | p99 | Worst (frame) | Late | LUTs / FFs | Pass |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Baseline | Headless | 7,311,446,688 | 2,749,797,522 | 2.659 | 44.67 | 22.385 | 34.477 | 40.076 | 45.445 (4,054) | 970 | 13,066 / 7,806 | 1/4 |
| Baseline | LCD | 8,483,133,758 | 2,750,905,245 | 3.084 | 38.50 | 25.972 | 35.151 | 40.720 | 46.106 (4,054) | 1,090 | 13,378 / 8,043 | 3/4 |
| Sprite samples | Headless | 7,210,845,145 | 2,654,443,951 | 2.717 | 45.30 | 22.077 | 33.782 | 38.016 | 45.469 (4,054) | 895 | 13,066 / 7,806 | 1/4 |
| Sprite samples | LCD | 8,417,538,710 | 2,655,542,502 | 3.170 | 38.80 | 25.771 | 34.484 | 38.658 | 46.136 (4,054) | 1,011 | 13,378 / 8,043 | 3/4 |
| Plane edges | Headless | 6,929,952,629 | 2,491,722,126 | 2.781 | 47.13 | 21.217 | 32.197 | 36.233 | 42.934 (4,054) | 696 | 13,066 / 7,806 | 1/4 |
| Plane edges | LCD | 8,242,825,140 | 2,492,826,911 | 3.307 | 39.63 | 25.236 | 32.909 | 36.925 | 43.585 (4,054) | 810 | 13,378 / 8,043 | 3/4 |
| Decode sum 64 | Headless | 6,290,748,009 | 2,501,474,213 | 2.515 | 51.92 | 19.260 | 29.104 | 32.940 | 38.258 (4,054) | 295 | 13,287 / 7,966 | 0/4 |
| Decode sum 64 | LCD | 7,944,263,516 | 2,502,814,423 | 3.174 | 41.11 | 24.322 | 29.841 | 33.689 | 38.932 (4,054) | 363 | 13,530 / 8,203 | 0/4 |
| Decode sum 256 | Headless | 6,195,557,232 | 2,501,607,458 | 2.477 | 52.72 | 18.968 | 28.634 | 32.331 | 37.644 (4,054) | 255 | 13,558 / 8,103 | 0/4 |
| Decode sum 256 | LCD | 7,904,152,661 | 2,502,939,803 | 3.158 | 41.32 | 24.199 | 29.319 | 33.009 | 38.298 (4,054) | 306 | 13,849 / 8,340 | 0/4 |
| BTB64 | Headless | 6,290,748,009 | 2,501,474,213 | 2.515 | 51.92 | 19.260 | 29.104 | 32.940 | 38.258 (4,054) | 295 | 13,349 / 7,962 | 1/4 |
| BTB64 | LCD | 7,944,263,516 | 2,502,814,423 | 3.174 | 41.11 | 24.322 | 29.841 | 33.689 | 38.932 (4,054) | 363 | 13,585 / 8,199 | 2/4 |
| BTB256 | Headless | 6,195,557,232 | 2,501,607,458 | 2.477 | 52.72 | 18.968 | 28.634 | 32.331 | 37.644 (4,054) | 255 | 13,631 / 8,099 | 0/4 |
| BTB256 | LCD | 7,904,152,661 | 2,502,939,803 | 3.158 | 41.32 | 24.199 | 29.319 | 33.009 | 38.298 (4,054) | 306 | 13,915 / 8,336 | 1/4 |
| Pipelined, BTB off | Headless | 6,596,068,209 | 2,491,868,007 | 2.647 | 49.52 | 20.195 | 30.593 | 34.503 | 40.398 (4,054) | 478 | 14,717 / 7,924 | 2/4 |
| Pipelined, BTB off | LCD | 8,077,302,430 | 2,492,972,615 | 3.240 | 40.44 | 24.730 | 31.242 | 35.209 | 41.049 (4,054) | 574 | 15,027 / 8,161 | 3/4 |
| Pipelined, BTB64 | Headless | 5,960,415,344 | 2,501,678,478 | 2.383 | 54.80 | 18.248 | 27.538 | 30.925 | 35.766 (4,054) | 178 | 15,031 / 8,080 | 0/4 |
| Pipelined, BTB64 | LCD | 7,829,502,080 | 2,503,018,460 | 3.128 | 41.72 | 23.971 | 28.252 | 31.652 | 37.143 (2) | 225 | 15,384 / 8,317 | 1/4 |
| Capacity only | Headless | 6,290,748,009 | 2,501,474,213 | 2.515 | 51.92 | 19.260 | 29.104 | 32.940 | 38.258 (4,054) | 295 | 13,323 / 7,962 | 2/4 |
| Capacity only | LCD | 7,944,263,516 | 2,502,814,423 | 3.174 | 41.11 | 24.322 | 29.841 | 33.689 | 38.932 (4,054) | 363 | 13,609 / 8,199 | 1/4 |
| Both reset changes | Headless | 6,290,748,009 | 2,501,474,213 | 2.515 | 51.92 | 19.260 | 29.104 | 32.940 | 38.258 (4,054) | 295 | 13,381 / 7,962 | 3/4 |
| Both reset changes | LCD | 7,944,263,516 | 2,502,814,423 | 3.174 | 41.11 | 24.322 | 29.841 | 33.689 | 38.932 (4,054) | 363 | 13,593 / 8,199 | 3/4 |
| **Selected** | Headless | 6,287,535,200 | 2,501,447,864 | 2.514 | 51.95 | 19.250 | 29.178 | 33.032 | 38.215 (4,054) | 299 | 13,361 / 8,188 | 2/4 |
| **Selected** | LCD | 7,944,243,265 | 2,502,845,466 | 3.174 | 41.11 | 24.322 | 29.842 | 33.686 | 38.940 (4,054) | 362 | 13,684 / 8,425 | 2/4 |
| Final, pipelined | Headless | 5,957,056,071 | 2,501,651,659 | 2.381 | 54.83 | 18.238 | 27.605 | 31.137 | 35.725 (4,054) | 183 | 15,000 / 8,306 | 0/4 |
| Final, pipelined | LCD | 7,829,482,616 | 2,503,050,117 | 3.128 | 41.72 | 23.971 | 28.248 | 31.650 | 37.142 (2) | 225 | 15,396 / 8,543 | 1/4 |
| Trial load 3 | Headless | 6,258,175,293 | 2,501,435,169 | 2.502 | 52.19 | 19.160 | 29.019 | 32.856 | 38.093 (4,054) | 288 | — | — |
| Trial load 4 | Headless | 6,261,556,309 | 2,501,595,779 | 2.503 | 52.16 | 19.170 | 28.991 | 32.841 | 38.041 (4,054) | 287 | — | — |
| Trial load 5 | Headless | 6,247,904,710 | 2,501,616,608 | 2.498 | 52.28 | 19.129 | 28.919 | 32.794 | 37.997 (4,054) | 284 | — | — |

## Why this design

1. **Stage fewer bytes.** [Sprite sampling and plane edges](../architecture/arty-a7-demo1.md#texture-reuse) removed 258,075,396 retired instructions headless. CPI rose, yet mean time fell from 22.385 to 21.217 ms. Both changes reuse the [baseline placements](arty.md#placement-with-portable-memory-leaves).
2. **Predict conditional branches and direct jumps.** The [64-entry branch target buffer](arty-branch-prediction.md#fpga-timing) reduced headless time a further 9.2%. The CPU retired more instructions because it polled TP1 and the UART more often. The decode sum and parallel target checks gave identical frame traces at each size. Only the parallel check at 64 entries passed both images. The larger table peaked at 62.251 MHz headless.
3. **Keep iterative multiplication.** The [pipelined multiplier](arty-multiplier.md) was tested alone and with BTB64. All later steps use BTB64. Separating [capacity and pending decisions from reset](arty-timing-margin.md) preserved both replay traces. The [selected design](arty-frame-counters.md) adds live counter snapshots and timed headless samples. With those changes the pipelined alternative simulated at 54.83 FPS headless, but its best headless route reached only 59.884 MHz. The selected Booth design passed two seeds per image. Seed 1 reached 69.104 MHz headless and 68.733 MHz with LCD output.
4. **Keep the compiler pinned.** [Scheduling trials](arty-compiler-timing.md) improved headless time by 0.41–0.63%. They changed both instruction order and layout. A second workload is needed to choose a latency.

The linked placement tables cover all 106 new routes, including early target checks, a separate BTB-off control, intermediate multiplier routes and the superseded seven-word snapshot. The early Booth snapshot produced the same two frame traces as the selected version. Intermediate pipelined routes without full replays have no frame-time entries.

## Open questions

* Investigate the scene around frame 4,054 and the `fetch.consume` path to the decode PC enable. Measure a larger data cache and a faster graphics clock separately.
* Check the value of `d.spot` and `d.fixdiv` on a second workload, review the private ISA encodings and measure energy per frame.
* Observe the LCD through a complete run on the selected bitstream. UART and SPI checks cannot confirm panel visibility.
