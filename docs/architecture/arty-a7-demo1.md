# DEMO1 on the Arty A7-100T

The Doom v1.9 shareware IWAD records DEMO1 on **E1M5**. Its 13-byte header is followed by 5,026 four-byte player commands and a single end marker. DoomGeneric runs one game tic per frame and stops after the final command, before the engine reports timedemo completion through its error path. The final 320 × 200 index buffer stays in on-chip graphics SRAM for inspection. There is no video output, sound or input loop.

Both guests use the [E1M1 bitstream, loader and memory map](arty-a7-e1m1.md). RD32IMD runs at 65 MHz and TP1 at 25 MHz. The software baseline runs the same demo with no TP1 submissions. Both use the on-board USB cable and the same DDR3L and SRAM paths.

## Run on the board

Follow the [Arty setup](arty-a7.md), initialize the LLVM and DoomGeneric submodules, configure with `cmake --preset default` and close other programs using UART B. Each command loads a volatile FPGA configuration and replaces the contents of the guest's DDR3L and graphics memory. Flash is untouched. Add `--serial SERIAL` to select one board.

```sh
python3 tools/arty/bringup.py demo1 --frames 40
python3 tools/arty/bringup.py demo1
python3 tools/arty/bringup.py demo1-cpu --timed
python3 tools/arty/bringup.py demo1 --timed
```

At 500,000 baud the loader needs about two minutes to upload and verify each image. Leave the board powered until the host reports a verified final frame.

* **Verification** checks a 32-bit digest for each completed frame. The guest waits for acknowledgement before reusing SRAM. The host also reads and compares all 64,000 indices at frames 1, 40 and the end. A digest mismatch triggers an immediate readback to `mismatch-N.idx`. The host leaves that frame in place and fails the run.
* **Timing** runs without per-frame hashing or host acknowledgements. The host measures elapsed monotonic time between the first and last complete three-byte frame markers. The full run covers 5,025 intervals. It includes the guest's marker writes and USB timing uncertainty. It excludes upload, game initialization, the first render and final readback. The host verifies every marker and the final 64,000 indices. Use verification mode for intermediate pixel checks.

Successful runs save `receipt.json` and `frame.idx` under `build/targets/arty-demo1-game-tp1/hardware/{verify,timed}/`. Software runs use `arty-demo1-game`. The short runs append `-40` to the mode directory. Check the UTC timestamp and guest hash when reusing a results directory.

## Measured playback

One Arty A7-100T ran the full TP1 verification followed by one timed cold boot per renderer. All three runs used the same FPGA bitstream. TP1 matched all 5,026 reference digests and the three raw checkpoints in verification mode. Both timed runs returned the same final 64,000 bytes as the native reference.

| Renderer | 5,025 intervals | Mean frame time | Frames/s |
|---|---:|---:|---:|
| RD32IMD software | 396.048 s | 78.82 ms | 12.69 |
| RD32IMD with TP1 | 330.243 s | 65.72 ms | 15.22 |

TP1 increased throughput by 19.9% and saved 13.10 ms per frame on average. The recording needs one rendered frame per tic to play at its original speed in this test. Reaching 35 frames/s would require another 2.30× throughput. This comparison covers one recording and includes the cost of staging data for TP1.

## Reproduce without hardware

```sh
cmake --build --preset default --target check-arty-demo1
```

The target builds the native reference and both guest images. The two `doom.arty_demo1` tests run the full recording in the functional interpreter and compare every digest and all three raw checkpoints. The TP1 test also checks for register writes on every frame. Both tests stop before the last acknowledgement, which would read the board-only performance counters. Run `check-arty-demo1-firmware` to repeat just these comparisons. They also run in `check-project`.

The focused Verilator run preloads DDR and checks three successive TP1 frames over the simulated UART, including DDR traffic, new TP1 writes for each frame and the final completion marker. The underlying E1M1 target checks the boot handshake, cache and board integration. The host tests cover short and full playback, missing markers, corrupt data and failure before acknowledgement.

## How the reference is defined

The native renderer, software guest and TP1 guest all require E1M5, active demo playback and one new tic per frame. The digest starts at 2166136261. For each little-endian word of four indices, XOR it into the accumulator, then multiply by 16777619 modulo 2³². [CheckDemo1.cmake](../../firmware/examples/doomgeneric/CheckDemo1.cmake) pins the SHA-256 of the complete digest stream and each raw checkpoint. Per-frame digests can collide. The three raw comparisons are byte-exact.

Three issues appeared beyond the existing 40-frame regression.

| First affected frame | Problem | DEMO1 change |
|---:|---|---|
| 140 | TP1 padded a short wall column with zeroes where Doom sampled bytes past the nominal height. | Stage the samples used by the projected wall. |
| 714 | A slightly negative sprite start wrapped to sample 127 in a short post. | Clamp the first sample to zero before drawing. |
| 2,046 | The last column of a composite door sampled the byte just past its allocation. | Initialize 127 extra bytes after the composite to cover the maximum overhang of a 128-byte column. |

The last two changes define previously out-of-bounds reads in both the native and guest renderers. The TP1 staging change is specific to the accelerated guest. The build applies these patches in its output directory. The pinned upstream checkout, E1M1 and the historical 40-frame benchmark keep their original sources. The first 40 frames still have the same concatenated SHA-256, `fd16448267e51b630a1d029b3f44727269c460609c7d28f87dfab62fc1deb8f9`.
