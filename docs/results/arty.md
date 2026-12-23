# Arty A7-100T board results

## DEMO1 on 2026-12-23

**44.77 FPS belongs to the seed 1 headless image.** There is no recorded board run for the seed 3 headless target in this snapshot. The revised LCD image delivered **38.55 FPS** with the picture visible through the last frame. The prototype reached the same rounded rate while its screen went black.

Each row identifies one historical `receipt.json` by UTC time and SHA-256 prefix. Verification compared all 5,026 native digests and all 64,000 indices at frames 1, 40 and 5,026. Timing measured 5,025 intervals between UART markers and checked only the final index buffer. Panel observations come from the [LCD test notes](arty-games.md#lcd-playback). UART success alone cannot establish visibility.

| UTC | Receipt | Output | Guest SHA-256 | Bitstream SHA-256 | Check | Seconds | FPS | Panel |
|---|---|---|---|---|---|---:|---:|---|
| 17:58:12 | `3cd656a6d6be` | Headless TP1 | `3efa1d4a696b` | `f9fe60fee00c` | Verify | — | — | Unknown |
| 18:02:02 | `79e6231f444f` | Headless TP1 | `3efa1d4a696b` | `f9fe60fee00c` | Timed | 112.242 | 44.77 | Unknown |
| 18:08:49 | `06b22e3ea9bd` | Headless CPU | `3a538ebdcd5d` | `f9fe60fee00c` | Verify | — | — | Unknown |
| 18:13:39 | `0f89ba113a38` | Headless CPU | `3a538ebdcd5d` | `f9fe60fee00c` | Timed | 172.041 | 29.21 | Unknown |
| 18:44:22 | `1903dbf242a3` | LCD classic, fast prototype | `2c0ab7596dba` | Unknown | Timed | 130.347 | 38.55 | Fail |
| 18:50:59 | `71a43ef9d5fc` | LCD classic, medium | `2c0ab7596dba` | Unknown | Verify | — | — | Pass |
| 18:55:25 | `80c1a1b4efa3` | LCD classic, fast revised | `2c0ab7596dba` | `c0bb8a2e9e85` | Timed | 130.363 | 38.55 | Pass |

### Hardware evidence

The original receipts recorded the guest hash but omitted hardware identity. The [headless measurements](arty-games.md#tp1-hardware-results) and [LCD measurements](arty-games.md#lcd-playback) at `6d2ead0` identify the following builds. Frequencies are routed estimates. The configured CPU, DDR controller and graphics clocks were 65, 83.33 and 25 MHz.

| FPGA target at the time | Bitstream SHA-256 prefix | Seed | CPU MHz | DDR MHz | Graphics MHz |
|---|---|---:|---:|---:|---:|
| `arty-a7-100t-e1m1` | `f9fe60fee00c` | 1 | 70.59 | 91.89 | 40.47 |
| `arty-a7-100t-lcd` | `c0bb8a2e9e85` | 1 | 69.54 | 94.65 | 38.82 |

The SHA-256 of the configuration payload (field `e` of the Series 7 bitstream) identifies hardware across repacks. Headless file `f9fe60fee00c` has payload `da6ff47997e1ed73dd4e54e4659960c16c7c9009e882a865d486099edf5520e2`. LCD file `c0bb8a2e9e85` and its repack `41d66a969463` have the same payload `3bf4374332db61d4676147f3b38ae0df5492abfd29294a3d75398ffa71f794d4`. Their headers differ only in the time of generation.

The source commit and dirty state of each run are unknown. The prototype and medium runs also lack a documented bitstream prefix, seed and route estimates. The medium verification ran at 16.25 MHz. The revised timing run used 8.125 MHz commands and 32.5 MHz pixels. No full digest pass is recorded for that revised image.

All seven receipts match the native final buffer SHA-256 prefix `0d12be0dfcb4`. The three verification receipts match the native digest stream prefix `45559a1c5a3e`.

## Read a new run

The [bring-up tool](../../tools/arty/bringup.py) checks the packaged `image.json` against both the bitstream and the route report before loading a copy named by its SHA-256. The manifest records the target, part, seed, per-clock constraints and routed estimates in MHz, netlist and boot memory hashes, and Git revision and dirty flag at packaging. A seed of `default` means no explicit nextpnr seed was supplied. The [packager](../../tools/arty/bitstream.py) records both the complete file hash for the loader and the configuration hash for hardware comparisons. The receipt also records the checkout at run time. In both records, `git_dirty` covers staged and unstaged tracked changes. Review `git_untracked` for additional source files. A UART-only upload to an already programmed FPGA leaves its hardware identity unknown.

Each mode keeps `runs/<UTC>-<id>/result.json` and its frame files in the existing output directory. A successful run advances `latest`. The original `receipt.json` and frame paths follow it. The standalone DDR test keeps its `hardware-ddr3.json` alias. A failed hardware check records `failure.json` and leaves the previous result selected.

For an observed LCD run, add `--ask-panel` and enter `pass`, `fail` or `unknown` after playback. A failure keeps the previous successful receipt. Without an observation the panel field stays unknown, even when every pixel matches.

## Placement after reset qualification

The reset sequencer at `d3dced6` qualifies calibration before it crosses clock domains. These nextpnr results include every placement tried on that change. Frequencies are routed estimates in MHz. A pass requires CPU ≥ 65, DDR controller ≥ 83⅓ and graphics ≥ 25, plus the interdomain delay checks. No board measurement is implied.

| Image | Seed | CPU | DDR | Graphics | Result |
|---|---:|---:|---:|---:|---|
| Headless | 1 | 57.53 | 96.33 | 41.49 | CPU miss |
| Headless | 2 | 68.06 | 94.36 | 42.25 | Pass |
| Headless | 3 | 60.44 | 81.13 | 38.68 | CPU and DDR miss |
| Headless | 4 | 61.92 | 89.99 | 42.40 | CPU miss |
| LCD | 1 | 62.30 | 86.84 | 37.12 | CPU miss |
| LCD | 2 | 60.82 | 92.21 | 35.62 | CPU miss |
| LCD | 3 | 64.94 | 85.53 | 39.17 | CPU miss |
| LCD | 4 | 66.23 | 80.46 | 37.15 | DDR miss |
| LCD | 5 | 67.07 | 93.83 | 38.99 | Pass |
| LCD | 6 | 65.57 | 88.77 | 40.15 | Pass |
| LCD | 7 | 64.03 | 88.22 | 39.14 | CPU miss |

For the common seeds 1–4, headless passed 1/4 with median CPU 61.18 MHz. LCD passed 0/4 with median CPU 63.62 MHz. The extra LCD attempts passed 2/3. These results show sensitivity to placement. They do not isolate the reset change from other differences in the netlist.

The headless and LCD netlist SHA-256 prefixes were `9c3b4c7ce0d8` and `91a97a0b1542`. At `89336d9` the explicit LCD clock parameter left all mapped cells and connections unchanged. The normal targets reproduced the selected routes and configuration payload hashes, headless seed 2 `8487d08ea950` and LCD seed 5 `55cfeec298e1`.
