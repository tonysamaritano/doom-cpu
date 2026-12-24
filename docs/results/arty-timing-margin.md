# Arty A7-100T CPU timing margin

**The 64-entry predictor and iterative Booth multiplier met all three clock requirements on three of four seeds for each image.** The [original design](arty-branch-prediction.md#fpga-timing) passed one headless seed and two LCD seeds. Headless seed 3 and LCD seed 2 remain selected. Their CPU limits rose from 66.738 to 70.111 MHz and from 70.922 to 71.762 MHz, respectively. The CPU still runs at 65 MHz.

## Where reset mattered

On six of the original eight routes, the longest CPU path passed through `running`. Reset release fed the decision to free a memory slot, which could determine whether EX advanced. Registering the stop signal would have delayed cancellation on DDR calibration loss. The clock and reset sequencer stayed unchanged.

1. **Capacity only.** Let MEM check LSU and adapter capacity during reset. Keep reset on handshakes. Both median CPU limits rose, but only one LCD seed passed. Seed 4 met CPU timing and missed DDR at 77.000 MHz.
2. **Capacity and pending decisions.** Also let MEM see interrupt and cancellation decisions before reset qualification. Let the adapter see the graphics bridge's registered return slot separately from its response valid. Both median CPU limits rose above the original 58.834 and 64.180 MHz, and both images cleared the minimum of two passing seeds.

In the second trial, none of the eight longest CPU paths included `running`. The headless miss ran from a WB value through LSU acceptance to the WB PC enable. The LCD miss ran from buffered fetch state through instruction consumption to the decode PC enable. Four placements per image measure sensitivity to seed choice. They do not guarantee a pass on another seed.

## Reset checks

The [core](../architecture/rd32imd-core.md#what-reset-cancels) still gates every request and architectural effect. The [adapter](../architecture/memory.md) can signal capacity on reset because the CPU cannot present a valid request. The simulator and synthesis interfaces use the same rule.

Yosys SAT compared the second trial with `e1ff9ad` from arbitrary matching state and common inputs. On reset the two CPUs could see different data-ready inputs. These comparisons were local experiments. The regular proofs retain assertions for LSU capacity, MEM completion, WB cancellation, interrupt timing and the graphics return slot.

* **Selected core.** All 175 output bits and 6,247 next-state bits matched with reset high and low. The base, M, Arty without the table, serial fetch and 19-stage divider configurations also matched.
* **Adapter and graphics.** Eight checks covered both images, both reset levels and both port sets. All 326 next-state bits and external effects matched. Only readiness at the CPU boundary could differ on reset. The check assumed the CPU issues no request during reset, which the core proof checks separately.
* **Optional pipelined multiplier.** All 6,378 next-state bits matched outside reset. During reset only `held_values[127:0]` and `held_op[3:0]` could differ. Reset clears MEM valid. An inductive check allowed different payloads whenever MEM held no valid multiply and proved identical outputs and matching payloads when the next multiply entered MEM.

The comparisons rejected three core faults, including retaining EX valid on reset, and six adapter faults in each of four configurations. Four additional faults in interrupt, cancellation, LSU capacity and graphics availability each failed a block proof.

## TP1 simulation at 65 MHz

Both trials matched the original iterative design byte for byte on the headless and LCD replays. Each of the four Verilator runs checked all 5,026 native digests. The guest SHA-256 prefixes stayed at `5be3c6612a6b` headless and `4580dd4efc71` LCD. The native digest stream stayed at `45559a1c5a3e`. The separate frames 2–40 regression held at 35,085,149 clocks and 13,424,625 retired instructions.

The table covers the 5,025 intervals after frame 1. CPI uses UART markers. LCD frame time uses SPI completions. A late frame exceeds 1/35 second.

| Output | UART clocks | Retired | CPI | FPS | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Headless | 6,290,748,009 | 2,501,474,213 | 2.514816 | 51.92 | 19.260 | 29.104 | 32.940 | 38.258 (4,054) | 295 |
| LCD | 7,944,263,516 | 2,502,814,423 | 3.174132 | 41.11 | 24.322 | 29.841 | 33.689 | 38.932 (4,054) | 363 |

## Placement results

All rows use 64 branch targets. The first two designs use `booth4`. The final pair changes just the multiplier to `pipelined-final` on top of both changes. Cells show CPU / DDR controller / graphics MHz. **Bold** requires 65 / 83⅓ / 25 MHz plus the board I/O, crossing and configuration checks. Median CPU frequency includes all four placements.

| Design, image | Seed 1 | Seed 2 | Seed 3 | Seed 4 | Median CPU MHz | Pass |
|---|---|---|---|---|---:|---:|
| Capacity only, headless | 63.629 / 92.747 / 41.341 | **69.488 / 96.834 / 42.867** | 64.205 / 94.366 / 39.276 | **66.173 / 91.266 / 43.689** | 65.189 | 2 / 4 |
| Capacity only, LCD | **67.833 / 95.402 / 37.860** | 64.280 / 85.785 / 39.730 | 60.783 / 89.904 / 36.157 | 65.976 / 77.000 / 37.945 | 65.128 | 1 / 4 |
| Both changes, headless | **67.792 / 97.494 / 36.410** | **65.058 / 96.731 / 39.043** | **70.111 / 94.563 / 39.830** | 55.182 / 97.371 / 41.609 | 66.425 | 3 / 4 |
| Both changes, LCD | **68.301 / 93.362 / 41.927** | **71.762 / 84.531 / 39.044** | 62.434 / 92.174 / 40.445 | **66.072 / 91.424 / 40.224** | 67.187 | 3 / 4 |
| Both + pipelined, headless | 58.353 / 89.000 / 38.826 | 61.690 / 93.765 / 40.811 | 51.953 / 71.093 / 33.040 | **73.046 / 90.860 / 39.973** | 60.022 | 1 / 4 |
| Both + pipelined, LCD | **66.410 / 94.643 / 41.622** | **66.177 / 88.826 / 37.936** | **67.445 / 90.293 / 40.443** | **65.024 / 94.162 / 42.109** | 66.293 | 4 / 4 |

The pipelined multiplier now meets the original median limits for both images, with one headless pass and four LCD passes. Headless seed 3 missed both CPU and DDR. Switching to the pipelined multiplier would require a different headless seed. Compared with the revised iterative design, its headless median fell by 6.403 MHz. The [earlier full simulations](arty-multiplier.md#full-demo1-simulation) measured 5.25% less headless frame time and 1.44% less LCD frame time at 65 MHz. This follow-up rerouted the multiplier and checked its reset behavior. It did not repeat the pipelined simulations or program the board.

### Area

The revised iterative design added 32 LUTs headless and eight with LCD output over the original. Flip-flop, DSP and block RAM counts stayed the same. Counts use Yosys LUT1–6, FD flip-flops, DSP48E1 and block RAM cells.

| Design, image | Netlist SHA-256 prefix | LUTs | FFs | DSP | RAMB36 / RAMB18 |
|---|---|---:|---:|---:|---:|
| Capacity only, headless | `5d33153d8b96` | 13,323 | 7,962 | 8 | 100 / 18 |
| Capacity only, LCD | `6496f14641a4` | 13,609 | 8,199 | 8 | 116 / 20 |
| Both changes, headless | `b9551ed61e46` | 13,381 | 7,962 | 8 | 100 / 18 |
| Both changes, LCD | `4f1a19ddeca7` | 13,593 | 8,199 | 8 | 116 / 20 |
| Both + pipelined, headless | `c924a9db9c83` | 14,972 | 8,080 | 8 | 100 / 18 |
| Both + pipelined, LCD | `cd07dbe9c0dd` | 15,382 | 8,317 | 8 | 116 / 20 |

## Reproduction

Use the [full TP1 replay targets](../architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation) and the [multiplier placement procedure](arty-multiplier.md#reproduction). The sweep used isolated directories with the generated synthesis, route and verification commands. Only the second trial is in the selected RTL. The first trial was an intermediate measurement. The [original multiplier results](arty-multiplier.md) use the design before either change.
