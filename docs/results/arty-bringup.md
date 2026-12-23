# Arty A7-100T bring-up results

These are the standalone CPU, SRAM, TP1 and DDR3L experiments documented at `6d2ead0`. That commit identifies the source of the notes. The exact build revisions and bitstream hashes are unknown unless listed. For the game system, see the [Arty board ledger](arty.md).

## RD32IMD clock and CPI

The [clock comparison](../architecture/arty-a7.md#rd32imd-clock-and-cpi) ran three Verilator models on the same indexed DEMO1 ROM. It checked 40 frame hashes and compared retired instructions over frames 2–40. The model used a one-cycle 8 MiB ROM and 8 MiB SRAM, with no scanout.

| Profile | Mean cycles/frame | CPI | MHz to match stock at 52 MHz |
|---|---:|---:|---:|
| Stock RD32IMD | 1,114,636 | 1.352 | 52.00 |
| Registered LSU response | 1,381,198 | 1.675 | 64.44 |
| Interlocked load use | 1,216,978 | 1.476 | 56.77 |

The interlock cost 9.18% more cycles per frame. Raising the clock from 52 to 65 MHz gained 25% in frequency and **14.49% in projected throughput**. The stock model projected 46.65 frames/s at 52 MHz. The interlocked model projected 49.30 at 60 MHz and 53.41 at 65 MHz. The board self-test exercised the core and on-chip SRAM. The frame rates come from simulation.

In the original 65 MHz self-test experiment, two of eight placements (default seed and seeds 1–7) met timing. Seed 4 reported 67.24 MHz and passed the UART self-tests on one Arty A7-100T. Twelve trials at 70 MHz with different seeds and weights fell short.

With the TP1-capable wrapper and TP1 disabled, nextpnr estimated 67.37 MHz for the 65 MHz self-test build at seed 8 and 67.10 MHz for the pixel build at seed 9. The settings used placement timing weight 40, criticality exponent 4 and alternate router weights.

## SRAM pixels at 65 MHz

The original [CPU pixel benchmark](../architecture/arty-a7.md#sram-pixel-benchmark) used a 624-byte ROM and placement seed 9. Its post-route estimate was 66.45 MHz. Each pass wrote 64,000 one-byte indices. The table compares a single simulated pass with the median of three hardware batches per mode on one Arty A7-100T. The final frame of each batch passed its checksum and all four complete readbacks matched the reference.

| Loop | RTL cycles/pixel | Board ms/pass | Output MB/s | Share of 60 Hz budget |
|---|---:|---:|---:|---:|
| Packed words | 0.345 | 0.339 | 188.87 | 2.0% |
| Scalar bytes | 5.001 | 4.906 | 13.04 | 29.4% |
| Textured spans | 12.284 | 12.093 | 5.29 | 72.6% |
| Textured columns | 12.305 | 12.095 | 5.29 | 72.6% |

One textured pass left about 4.57 ms at 60 Hz or 16.48 ms at 35 Hz. The difference between the span and column medians fell within the observed variation. The packed rate applies to data already available four pixels at a time.

## TP1 wall and floor jobs

The [shared SRAM benchmark](../architecture/arty-a7.md#tp1-wall-and-floor-jobs) put the CPU, TP1 and 128 KiB of SRAM on one clock. The 25 and 65 MHz pin simulations used the same 1,492-byte ROM and gave identical cycle counts per pass. Only the **25 MHz** image ran on the board.

| Job | Simulated cycles | Cycles/pixel | Arty median at 25 MHz | Arty MPix/s | Share of a 60 Hz frame |
|---|---:|---:|---:|---:|---:|
| One full plane | 84,260 | 1.317 | 3.367 ms | 19.01 | 20.2% |
| 320 full-height wall columns | 129,084 | 2.017 | 5.156 ms | 12.41 | 30.9% |

Each hardware result is the median of three batches of 2,048 passes on one A7-100T. The host timed UART markers, so the figures include USB scheduling variation. A pass includes CPU submission, queue stalls, setup, drawing and the final fence. A game frame also needs visibility, shading choices, sprites and display output.

### Shared-clock timing

The 65 MHz netlist used 32 RAMB36E1 blocks for the 128 KiB SRAM, eight DSP48E1s, 8,224 LUT2–LUT6 cells and 4,499 flip-flops. The LUT count excludes distributed memory.

| Build target | Shared clock | Seed | Post-route estimate | Result |
|---|---:|---:|---:|---|
| `arty-a7-100t-tp1` | 25 MHz | 9 | 38.35 MHz | Passed timing and hardware checks |
| `arty-a7-100t-tp1-65` | 65 MHz | 4 | 34.43 MHz | Failed timing, never loaded |

A 65 MHz cycle lasts 15.38 ns. The critical path took 29.04 ns, including 25.49 ns of routing. It started at CPU writeback control (`w_class[3]`), crossed the CPU and TP1 grants in the [SRAM arbiter](../../rtl/memory/sram_arbiter.v) and ended at the clock enable for TP1’s colormap refill address. These estimates describe the integrated design. Neither placement established the maximum frequency of TP1 alone.

## DDR3L refresh and throughput

The [controller pin test](../architecture/arty-a7-ddr3.md#refresh-timing) observed refresh gaps up to 8.196 µs with the original 7.8 µs idle count. The [refresh patch](../../cmake/designs/xc7-ddr3-refresh.patch) reserves 50 controller clocks (600 ns) to drain requests, precharge and refresh.

One A7-100T [standalone DDR3L trial](../architecture/arty-a7-ddr3.md#read-the-numbers) recorded at `0798932` used a 12 ns controller period. The 16-bit bus had a theoretical peak of 1,333.33 MB/s.

| Workload | Controller clocks | Calculation | Result |
|---|---:|---|---:|
| Two sequential 256 MiB writes | 35,063,324 | 536,870,912 bytes in 0.42076 s | 1,275.96 MB/s |
| 65,536 isolated 16-byte reads | 745,909 | 745,909 × 12 ns ÷ 65,536 | 136.58 ns/read |

Overlapping writes reached about 95.7% of peak. Each scattered read waited for the previous reply. A CPU miss also pays for the cache adapter, arbitration, clock crossings and the other beats in the line.
