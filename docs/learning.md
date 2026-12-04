# Lessons from building RISC-DOOM

## Fetch latency and pipeline throughput

Our first wall renderer averaged 4.33 cycles per retired instruction. The
surprise was that two independent arithmetic instructions also took about four
clocks each. That straight-line test exposed the limit before we had to guess
how much of the wall benchmark was spent waiting on data dependencies.

The ROM could accept a read every clock. Our original fetch unit requested a
word, waited for the reply, handed it to decode, then selected the next address.
A one-cycle ROM hit still left three empty decode slots between instructions.

We changed fetch so it can offer B on the same edge that decode takes the
response for A. With a one-cycle ROM and decode ready, it now delivers a word
every clock. If decode stalls, fetch saves the returned word. This keeps the
existing limit of one unanswered read and needs no instruction cache. Caching
addresses a different question: how expensive is it to get the word from the
underlying memory?

| RD32I workload | Original fetch | Pipelined fetch |
|---|---:|---:|
| Two independent instructions, retirement interval | 8 cycles | 2 cycles |
| 64×64 wall draw at `-O2` | 375,277 cycles | 263,027 cycles |
| Instructions retired during draw | 86,662 | 86,662 |
| Cycles per retired instruction | 4.33 | 3.04 |

The same firmware produced Adler-32 `3d73ec9c` both times. Drawing took about
30% fewer clocks. The remaining CPI includes effects such as register
dependencies, redirects and memory waits. Measuring each cause requires stall
instrumentation. These are simulated clock counts; achievable clock frequency
on the FPGA is a separate measurement.

To apply this lesson again, compare an independent instruction stream with the
real workload, change one bottleneck, and rerun both. Reproduce the wall
measurement with `cmake --build --preset default --target benchmark-wall-poc`.
