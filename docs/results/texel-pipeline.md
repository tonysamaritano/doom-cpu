# TP0 and TP1 on indexed DEMO1

See the [texel pipeline verification procedure](../architecture/texel-pipeline.md#verification) for the simulation targets and counter definitions.

The one-cycle ROM/SRAM RTL benchmark compares 40 frame hashes with native
Doom. Frames 2–40 give these means with the same RD32IMD core.

| Per-frame measurement | TP0 | TP1 |
|---|---:|---:|
| CPU clocks | 765,506 | 440,551 |
| Retired instructions | 496,024 | 277,616 |
| Pixel engine busy / frame clocks | 15.11% | 23.78% |
| Either setup or pixel engine busy / frame clocks | 15.11% | 26.75% |
| Fence wait clocks | 0 | 28,569 |
| Submission stall clocks | 0 | 20,898 |

The TP1 setup path and pixel engine were simultaneously busy for 59,098 clocks
per frame. A legacy TP0 ROM on the TP1 board reproduces the TP0 frame timings.
Nangate45 mapped area for the standalone peripheral rose from 20,169 to
94,000 µm², including two 64×32 SRAM banks on TP0 and fourteen on TP1.
These are cycle and mapped-area measurements. Wall-clock throughput on a
physical device also depends on its achieved clock frequency.
