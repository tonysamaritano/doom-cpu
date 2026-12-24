# Scheduling for the Arty core

**Test a separate Arty scheduling model.** Raising load latency to three, four or five with a six-clock branch penalty saved 0.41–0.63% in headless DEMO1 simulation. No trial introduced a new late frame. Five saved the most clocks here, but four was slower than three overall and slower than the control in 35 intervals. Three and five improved every interval. Each binary also moved code and data. [Layout alone can affect timing](arty-frame-counters.md#what-the-measurement-costs).

Compare all three settings on a second workload and repeat both full TP1 replays before choosing one. Keep the one-cycle-memory profiles on the generic model and verify their binaries remain byte-identical.

## What a dependent instruction costs

The [pinned fork](../../toolchain/llvm-project) defines `RD32IModel` in `llvm/lib/Target/RD32I/RD32I.td`. Verilator ran the [Arty SoC](../architecture/arty-a7-soc.md) at 65 MHz with BTB64, Booth multiplication and iterative division. The first four rows measure EX advance from producer to dependent ALU consumer with warm caches and an initially empty completion queue. Branch costs are extra clocks to the next retirement.

| Operation | LLVM clocks | Arty clocks in simulation |
|---|---:|---|
| `lw`, `lbu`, `d.lbux` | 2 | 4 from scratch SRAM, 5 on DDR cache hit |
| M multiply family, `d.fixmul` | 20 | 21 |
| M divide and remainder, `d.fixdiv` | 35 | 36, or 3 for a saturating `d.fixdiv` including zero divisor |
| Integer add, `d.spot` | 1 | 1 |
| Conditional misprediction | 3 | 6 for either wrong direction, 0 for a correct prediction |

In warmed 33-instruction loops, a load dependency added 2, 1 or 0 clocks at retirement with zero, one or two intervening ALU instructions. Starting isolated pairs at identical queue occupancy gave 1, 0 or 0. Repetition includes the change in queue occupancy. One independent instruction hides only the last clock of a multiply or divide. Direct jumps cost four extra clocks on a cold entry and zero on a hit. Indirect jumps cost six.

## Headless TP1 simulation

Isolated Clang builds at `c11305f` recompiled 84 C objects at `-O2` with assembly and libraries held fixed. The control and a branch-only change to `MispredictPenalty=6` reproduced the shipped binary. Varying both `LoadLatency` and the explicit `WriteRDLoad` latency changed 52 objects per trial, including instruction placement. Store latency and both resource release times stayed at two. All four [full runs](../architecture/arty-a7-demo1.md#time-tp1-frames-in-simulation) matched 5,026 native digests. Late intervals exceeded 1/35 second.

| Load / branch | Guest SHA-256 prefix | Clocks | Retired | CPI | Mean ms | p95 ms | p99 ms | Worst ms (frame) | Late |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 2 / 3 | `7cdcdd1c6466` | 6,287,535,200 | 2,501,447,864 | 2.5136 | 19.250 | 29.178 | 33.032 | 38.215 (4,054) | 299 |
| 3 / 6 | `154461b7c7cb` | 6,258,175,293 | 2,501,435,169 | 2.5018 | 19.160 | 29.019 | 32.856 | 38.093 (4,054) | 288 |
| 4 / 6 | `bfcd0be60e36` | 6,261,556,309 | 2,501,595,779 | 2.5030 | 19.170 | 28.991 | 32.841 | 38.041 (4,054) | 287 |
| 5 / 6 | `7728f247fadc` | 6,247,904,710 | 2,501,616,608 | 2.4975 | 19.129 | 28.919 | 32.794 | 37.997 (4,054) | 284 |

## Where scheduling could help

Outside polling loops, ordinary loads blocked decode for 1,335,408,424 of the baseline’s 6,287,535,200 clocks. Another 21,367,904 involved `d.lbux`. The trace counted only consumers that later retired, with EX and MEM ready at the stall. It excluded ambiguous producers. These counts include time waiting on memory.

At 338 disjoint sites, independent ALU instructions within four positions could fill gaps without crossing a basic block boundary or changing memory order. The estimate allows up to two slots per use, subtracts existing gaps and caps each site at its measured stalls.

| Function | Sites | Blocked clocks at those sites | Candidate slots |
|---|---:|---:|---:|
| [`memcpy`](../../firmware/examples/doomgeneric/arty_memory.c) | 2 | 203,196,955 | 70,304,077 |
| `R_RenderSegLoop` | 11 | 53,926,337 | 21,296,819 |
| `V_DrawPatch` | 4 | 33,168,725 | 10,818,000 |

For example, the word copy can advance the source pointer and decrement the count between `lw` and `sw`. All sites together offer an optimistic 130,839,623 slots (2.08%). Moving work can expose other stalls. The three-clock load trial reduced decode interlocks by 153,219,664 clocks across all instructions, but EX spent 127,546,714 more clocks unable to advance. The net saving across all pipeline effects was 29,359,907 clocks (0.47%).

The trials left the pinned compiler and shipping builds unchanged. The [board measurements](arty.md) use the original guest.
