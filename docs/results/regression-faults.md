# Fault trials

## Console hardware on 2026-12-28

Each simulation and proof sample changed one site at a time in the MAC, video sender, capture, panels or flash reader. These are detection counts for those edits only.

| Sites | Revision | Seed | Block tests and proofs | Including system tests |
| --- | --- | ---: | ---: | ---: |
| First | `dc2c2a7` | 860128 | 33/36 | 34/36 |
| Fresh | `9f3f8db` | 860129 | 34/36 | 35/36 |

The first block tests missed transmit during reset, a damaged preamble and a Pico reset partway through a line. System tests caught the transmit fault. Repeating the three known edits at `9f3f8db` caught **3/3** at block level.

The fresh draw excluded previous sites. Block tests missed an overwrite of unread receive data and a UDP checksum error at a folded sum of `0x7fff`. The short DEMO1 replay caught the checksum error. Repeating those known edits at `a001e12` caught **2/2** at block level. The tested RTL stayed unchanged.

## Mixed and firmware samples on 2026-12-25

The first mixed sample caught **48/60** functional faults, but firmware
caught only **4/10**. After adding tests, a separate firmware sample caught
**7/10**. Each number is a result for a finite sample of single edits in
simulation or proof. It does not estimate coverage of arbitrary defects.

| Trial | Core | Cache | Adapter | TP1 | LCD | Firmware | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A, operator changes | 6 | 10 | 8 | 10 | 9 | 10 | 53/60 |
| B, mixed faults | 7 | 8 | 10 | 10 | 9 | 4 | 48/60 |
| B, same sites after fixes | 7 | 9 | 10 | 10 | 10 | 10 | 56/60 |
| C, held-out firmware | | | | | | 7 | 7/10 |

Only wrong behavior, failed proofs and failed program execution count.
Hash checks, compiler warnings and changed timing alone earn no credit.
Diagnostic copies allowed execution past warnings. Two B cases then failed
functionally, cache 4 and TP1 10. All production builds keep fatal warnings.

B missed core 2, 3 and 6 and cache 7 (wider internal signals), cache 2
(replay), LCD 5 (panel initialization) and firmware 3, 4, 5, 9, 10 and 11.
The added tests check cache replay, SPI initialization, short walls, E1M1
startup, file errors and standalone restart. A repeat on known sites
measures the fixes. Only C tests the new firmware suite on fresh sites.

C caught the unaligned copy, wrap, palette, early restart, TP1 status,
offset and argument-count faults. Timing alone flagged 5 (clock update),
9 (byte loop, 20.9% more instructions) and 10 (missing wait after playback).
Case 10 still passed two simulated restarts. Any later check for a fresh button press is outside this score.

## Sites

A and B used `4acde4d` with seeds 860125 and 860126. C used `990d38f`
with seed 860127. The lists below give the filename, one-based line and
zero-based column in draw order. B replaced equivalent adapter edits
2, 6, 7 and 10 (disjoint bits, read-only data, reset selector and disabled
UART) and firmware 2 and 8 (a slot permutation and disjoint key fields).
C excluded moved duplicate 6 before testing and replaced equivalent 8
(disjoint LCD flags). The next draws filled those places.

### A

- Core — `risc_doom_core.v 156.60, 660.50, 428.46, 660.60, 693.43, 343.56, 496.38, 706.50, 672.40, 155.31`
- Cache — `arty_cache.v 82.23, arty_cache_ddr.v 34.28, 31.41, arty_cache.v 78.27, arty_cache_ddr.v 29.21, arty_cache.v 55.42, arty_cache_ddr.v 61.29, arty_cache.v 98.34, arty_cache_ddr.v 33.27, arty_cache.v 55.29`
- Adapters — `risc_doom_soc.v 101.24, 112.47, 89.48, 71.26, 391.44, 91.54, 92.30, 100.31, 229.43, 112.63`
- Tp1 — `texel_pipeline_v1.v 143.58, 161.58, 326.35, 99.27, 359.34, 296.61, 101.27, 54.41, 113.36, 95.34`
- Lcd — `pico_lcd.v 246.52, 262.30, arty_lcd.v 25.39, pico_lcd.v 274.34, arty_lcd.v 165.36, 128.50, pico_lcd.v 218.30, 208.26, arty_lcd.v 25.23, 26.26`
- Firmware — `arty_edges.h 15.28, 14.27, arty_fuzz.h 22.22, arty_samples.h 44.18, arty_fuzz.h 15.36, arty_samples.h 42.43, 25.44, 42.35, arty_edges.h 14.39, arty_samples.h 42.49`

### B

- Core — `risc_doom_muldiv.v 384.16, risc_doom_core.v 254.27, risc_doom_lsu.v 38.21, risc_doom_muldiv.v 96.37, risc_doom_execute.v 48.12, risc_doom_lsu.v 36.43, risc_doom_core.v 840.16, risc_doom_alu.v 19.29, risc_doom_core_ex.v 65.46, risc_doom_muldiv.v 148.43`
- Cache — `arty_cache_bank.v 144.28, instruction_cache.v 59.28, async_fifo.v 55.35, arty_cache_bank.v 67.64, arty_cache.v 82.16, arty_cache_ddr.v 60.19, arty_cache_bank.v 26.20, arty_cache.v 56.51, async_fifo.v 28.60, 51.12`
- Adapters — `risc_doom_soc.v 138.33, risc_doom_system.v 44.42, arty_graphics.v 103.63, 231.24, risc_doom_soc.v 97.37, 395.50, arty_perf.v 38.12, arty_game_soc.v 132.33, 327.16, risc_doom_soc.v 267.32, arty_game_soc.v 299.12, 256.29, risc_doom_system.v 44.30, 34.46`
- Tp1 — `texel_pipeline.v 188.48, texel_pipeline_v1.v 88.38, texel_setup.v 357.43, texel_pipeline.v 118.34, 78.45, 423.16, texel_pipeline_v1.v 251.16, 236.61, texel_setup.v 573.16, 532.12`
- Lcd — `arty_lcd.v 79.31, 184.33, pico_lcd.v 273.24, 311.28, 51.29, arty_lcd.v 120.27, pico_lcd.v 271.24, 246.24, arty_lcd.v 128.70, 109.12`
- Firmware — `arty_edges.h 13.37, arty_tp1.c 159.21, 166.45, libc_port.c 34.4, e1m1_platform.c 75.4, arty_samples.h 25.23, benchmark_platform.c 316.19, arty_tp1.c 148.45, e1m1_platform.c 93.8, benchmark_platform.c 373.8, libc_port.c 84.4, benchmark_platform.c 148.8`

### C

- Firmware — `arty_memory.c 14.25, arty_samples.h 60.12, benchmark_platform.c 120.42, 286.43, 290.8, arty_samples.h 19.50, arty_tp1.c 90.24, benchmark_platform.c 350.40, arty_memory.c 20.39, benchmark_platform.c 354.37, demo1_cpu.h 18.16, benchmark_platform.c 277.64`
