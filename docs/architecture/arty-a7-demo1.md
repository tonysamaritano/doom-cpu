# DEMO1 on the Arty A7-100T

The Doom v1.9 shareware IWAD records DEMO1 on **E1M5**. Its 13-byte header is followed by 5,026 four-byte player commands and a single end marker. DoomGeneric runs one game tic per frame and stops after the final command, before the engine reports timedemo completion through its error path. The final 320 × 200 index buffer stays in on-chip graphics SRAM for inspection. There is no video output, sound or input loop.

Both guests use the [E1M1 bitstream, loader and memory map](arty-a7-e1m1.md). RD32IMD runs at 65 MHz and TP1 at 25 MHz. The software baseline runs the same demo with no TP1 submissions. Both use the on-board USB cable and the same DDR3L and SRAM paths.

## Run on the board

Follow the [Arty setup](arty-a7.md), initialize the LLVM and DoomGeneric submodules, configure with `cmake --preset default` and close other programs using UART B. Each command loads a volatile FPGA configuration and replaces the contents of the guest's DDR3L and graphics memory. Flash is untouched. Add `--serial SERIAL` to select one board.

```sh
python3 tools/arty/bringup.py demo1 --frames 40
python3 tools/arty/bringup.py demo1
python3 tools/arty/bringup.py demo1-cpu
python3 tools/arty/bringup.py demo1-cpu --timed
python3 tools/arty/bringup.py demo1 --timed
```

At 500,000 baud the loader needs about two minutes to upload and verify each image. Leave the board powered until the host reports a verified final frame.

* **Verification** checks a 32-bit digest for each completed frame. The guest waits for acknowledgement before reusing SRAM. The host also reads and compares all 64,000 indices at frames 1, 40 and the end. A digest mismatch triggers an immediate readback to `mismatch-N.idx`. The host leaves that frame in place and fails the run.
* **Timing** runs without per-frame hashing or host acknowledgements. The host measures elapsed monotonic time between the first and last complete three-byte frame markers. The full run covers 5,025 intervals. It includes the guest's marker writes and USB timing uncertainty. It excludes upload, game initialization, the first render and final readback. The host verifies every marker and the final 64,000 indices. Use verification mode for intermediate pixel checks.

Successful runs save `receipt.json` and `frame.idx` under `build/targets/arty-demo1-game-tp1/hardware/{verify,timed}/`. Software runs use `arty-demo1-game`. The short runs append `-40` to the mode directory. Check the UTC timestamp and guest hash when reusing a results directory.

## Texture reuse

Both renderers keep Doom's draw order. A wall segment often uses one texture for many columns, but successive columns can sample different parts of that texture. The guests reuse the source data across segments and frames. The stack stays in DDR3L.

* **TP1** uses [graphics SRAM](../../firmware/examples/doomgeneric/e1m1_tp1.c) for 512 opaque wall columns of 128 bytes each and eight 4 KiB floor or ceiling textures. The CPU resolves each column on first use and gives TP1 its local address before submitting the job. A four-way table uses the translated texture number and wrapped column. Flats use the translated lump number. This keeps animated textures distinct and avoids stale pointers when Doom reclaims a lump. A hit leaves the queue running. Before overwriting a populated slot, the CPU waits for queued work to finish. Replacement is first in, first out within each set or the flat pool.
* **CPU only** builds a [column pointer table](../../firmware/examples/doomgeneric/patches/demo1-cpu-columns.patch) on first use of each wall texture. Composite columns stay allocated for the demo. Read-only patches, sprites and flats come directly from the [embedded IWAD](../../firmware/examples/doomgeneric/demo1_cpu.h). This works because the guest uses one immutable, aligned WAD. The CPU's data cache serves repeated reads without copying texels through the graphics bridge.

The accelerated guest reserves 64 KiB for the index buffer, 64 KiB for wall columns, 32 KiB for flats and 16 KiB for short walls and sprite samples. The latter use a separate ring because a job may populate only a few of the 128 possible indices. View, lighting, clipping and descriptor data plus alignment take 67.5 KiB, leaving 12.5 KiB of the 256 KiB graphics SRAM. Plane descriptors can turn over independently of the flats they reference.

The functional interpreter measured the following averages for frames 2–5,026, comparing the original firmware at `7d5e6e5` with the resident version on the same recording. These are CPU uploads into graphics SRAM. They exclude framebuffer stores and do not measure DDR3L bus traffic.

| TP1 staging per frame | Original | With reuse |
|---|---:|---:|
| Full wall column copies | 478.445 | 1.606 |
| Flat copies | 9.889 | 0.584 |
| Store requests | 57,770 | 16,894 |
| Bytes written | 124,677 | 25,529 |

### Where the CPU samples textures

A separate CPU-only Verilator experiment placed the first two distinct 4 KiB flats in either CPU scratch SRAM or graphics SRAM. The two test images differed only in their SRAM addresses. Both passed all 40 RTL frame checks. The table covers frames 2–40 with TP1 idle, after filling the two slots. The clock rates were 65 MHz for the CPU and 25 MHz for graphics.

| CPU source | Total CPU cycles | DDR read bursts | Cycle change |
|---|---:|---:|---:|
| IWAD via data cache | 167,760,183 | 757,056 | Baseline |
| CPU scratch SRAM | 166,449,153 | 715,676 | −0.78% |
| Graphics SRAM | 181,486,514 | 715,676 | +8.18% |

Both SRAM placements reduced DDR reads. The graphics bridge took about 16 CPU cycles per sample compared with two in private SRAM. TP1 reads graphics SRAM locally. The small CPU gain from reserving 8 KiB of scratch was specific to this opening scene, so the full CPU guest keeps the direct IWAD path.

## Measured playback

The same Arty A7-100T and FPGA bitstream ran the original firmware at `7d5e6e5` and the updated guests. Each renderer uses the pinned DoomGeneric revision `e257a095` and Doom v1.9 shareware IWAD. Both updated guests matched all 5,026 native frame digests in verification mode and all 64,000 indices at frames 1, 40 and 5,026. Each timing below is one cold boot with a separate final-frame comparison.

| Renderer | Firmware | 5,025 intervals | Mean frame time | Frames/s | Throughput gain |
|---|---|---:|---:|---:|---:|
| RD32IMD software | Original | 396.048 s | 78.82 ms | 12.69 | — |
| RD32IMD software | Direct IWAD and column tables | 379.304 s | 75.48 ms | 13.25 | 4.4% |
| RD32IMD with TP1 | Original | 330.243 s | 65.72 ms | 15.22 | — |
| RD32IMD with TP1 | Resident columns and flats | 221.076 s | 44.00 ms | 22.73 | 49.4% |

With texture reuse, TP1 delivered 1.72× the throughput of the updated software renderer and saved 31.49 ms per frame on average. The recording needs one rendered frame per tic to play at its original speed in this test. At 35 frames/s the budget is 28.57 ms, so the TP1 guest still needs to save 15.42 ms per frame on average. These results cover one recording and include the cost of staging data for TP1.

The SHA-256 prefixes for the verified and timed runs were `0377c6e608ca` for the updated software guest and `41b4dbf8612f` for the updated TP1 guest. Both ran on bitstream `86f9b9453221`. The digest stream matched the pinned native reference `45559a1c5a3e`.

## Reproduce without hardware

```sh
cmake --build --preset default --target check-arty-demo1
```

The target builds the native reference and both guest images. The two `doom.arty_demo1` tests run the full recording in the functional interpreter and compare every digest and all three raw checkpoints. The TP1 test also checks for register writes on every frame. Both tests stop before the last acknowledgement, which would read the board-only performance counters. Run `check-arty-demo1-firmware` to repeat just these comparisons. They also run in `check-project`.

Run `ctest --preset default -V -R '^doom[.]arty_demo1[.]tp1$'` to see the mean CPU staging stores and bytes for frames 2–5,026. The test counts store widths above the first 64 KiB of graphics SRAM. Its 40 KiB per frame limit allows changes to transient staging while catching a return to copying every wall column or every flat.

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
