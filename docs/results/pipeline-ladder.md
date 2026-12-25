# What each pipeline step is worth

The `history` ladder rebuilds the RD32IMD core one optimization at a time, in the order the project added them. Every rung runs the same Doom ROM, retires the same 845,704.5 instructions per frame over frames 3–10 and matches native Doom's frame hashes. Only the clock count changes.

```sh
cmake --build --preset default --target sweep-microarch-history
```

| Step | Commit | Clocks/frame | CPI | Nangate45 µm² | xc7 LUT / FF (Yosys estimate) |
|---|---|---:|---:|---:|---:|
| Base core | 1698018 | 3,794,138 | 4.486 | 21,071 | 3,494 / 1,980 |
| + Pipelined fetch | 880d1d6 | 3,258,562 | 3.853 | 20,961 | 3,492 / 1,979 |
| + Operand forwarding | 82ea364 | 2,294,463 | 2.713 | 22,063 | 3,844 / 1,982 |
| + Load completion on the response edge | 0cddf29 | 1,938,774 | 2.292 | 22,100 | 3,867 / 1,982 |
| + LSU offer on the issue edge | ed54da0 | 1,583,086 | 1.872 | 21,548 | 3,866 / 1,914 |
| + Redirect target on the WB edge | 3a9d71e | 1,524,151 | 1.802 | 21,546 | 3,869 / 1,914 |
| + Radix-4 Booth multiply | 47c8648 | 1,473,393 | 1.742 | 21,657 | 3,929 / 1,916 |
| + Two data accesses in flight | 1cf33f8 | 1,193,690 | 1.411 | 23,526 | 4,336 / 2,088 |
| + Backward branch prediction | cb89aaf | 1,145,009 | 1.354 | 23,621 | 4,246 / 2,091 |
| Final + 2 KiB I-cache | 255dd16 | 1,934,348 | 2.287 | 46,446 | 5,207 / 2,706 + 32 Kbit RAM |

Clocks are means over frames 3–10 with one-cycle ROM and SRAM. Each step is measured on top of the steps above it, so its saving depends on the order. Forwarding saves most here because the base core stalls every dependent instruction until writeback. The two LSU steps each remove exactly one clock from every data access. The I-cache is direct mapped with one-word lines. About 21% of Doom's instruction fetches miss, and each miss costs about four clocks, so it can only lose against a ROM that already answers in one cycle. Nangate45 area includes the cache's SRAM macro. The xc7 counts exclude it and list its size instead. They come from Yosys `synth_xilinx` without DSP, block RAM or LUT RAM, not from Vivado.

On the RD32IMD SoC with the `tp0` texel peripheral, the indexed Doom benchmark averages **765,506.4 clocks/frame over frames 2–40** with one-cycle ROM and SRAM.

## The same steps with tp0

Build `sweep-microarch-history-tp` to run the tp0 firmware across the same cores. Each rung matches the native frame hashes. The clock and retirement means and CPI below use frames 3–10 with one-cycle ROM and SRAM.

| Core rung | Clocks/frame | Retired/frame | CPI |
|---|---:|---:|---:|
| base | 2,485,345.4 | 527,575.4 | 4.711 |
| fetch | 2,066,933.6 | 527,575.4 | 3.918 |
| forwarding | 1,464,300.4 | 527,575.4 | 2.776 |
| load-bypass | 1,267,857.4 | 527,575.4 | 2.403 |
| lsu-offer | 1,071,414.4 | 527,575.4 | 2.031 |
| redirect | 1,021,053.5 | 527,575.4 | 1.935 |
| booth | 970,295.4 | 527,575.4 | 1.839 |
| outstanding | 837,744.1 | 527,575.4 | 1.588 |
| predict | 807,116.4 | 527,575.4 | 1.530 |
| icache | 1,611,332.8 | 527,575.4 | 3.054 |

The core areas are given in the preceding table. The shared tp0 peripheral occupies 20,272.13 µm² on Nangate45, including its two 64 × 32 colormap RAMs.
