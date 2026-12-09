# Regular-span acceleration experiment

## DEMO1 gate result

| Frames 2–40 | Baseline RTL | Reference model |
|---|---:|---:|
| CPU clocks/frame | 765,506 | 669,191 |
| TP0 busy | 15.11% | 16.36% |
| Pixel engine busy | 15.11% | 15.38% |
| Total TP0 busy clocks/frame | 115,691 | 109,479 |

The reference model saves 96,316 clocks/frame (12.58%). The four timing scenarios save 9.63–12.97%. All 7,398 span commands matched across 276 regular visplanes in 40 frames. Substituting the generated commands at the original enqueue cycles reproduced every native frame hash. Changing the texture coordinates on frame 1 changed 22,428 indexed pixels and only that frame's hash.

The model supports proceeding to a span-only RTL experiment. Frame timing includes a blocking completion poll for each plane. A new implementation will need measurement of the setup unit, memory traffic, firmware and achieved clock frequency.

## Reproduction

Run these commands with Python 3.10 or newer from the experiment worktree. Set `source` to the checkout with the existing default-preset `rd32imd-tp-index-bench-sim` build, the corresponding firmware ELF and ROM, and the verified 40-frame receipt. Capture reads that checkout and writes its outputs under this worktree's ignored `build/` tree.

```sh
source=/Users/tonysamaritano/repos/doom-cpu
capture=build/span_gate
receipt="$source/build/targets/rd32imd-tp-index-bench-sim/tests/receipt-parity"

python3 tools/span_gate/capture.py "$source"
python3 tools/span_gate/model.py "$capture"
DOOM_SPAN_REPLAY="$PWD/$capture/predicted-spans.csv" \
    python3 tools/span_gate/capture.py "$source" --output "$capture/command-replay"
python3 tools/span_gate/calibrate_service.py "$capture"
python3 tools/span_gate/replay_timing.py "$capture/events.csv" "$capture/demand.bin" \
    "$receipt/intervals.csv" "$capture/timing"
```

Use `capture.py --baseline <directory>` to select a different verified receipt. Supply the same directory's `intervals.csv` to the timing replay. Its outputs are `timing.json` for scenario summaries and `timing.csv` for all 39 measured frame intervals in each scenario.

The baseline probe verifies all 40 indexed frame hashes and all 39 counter intervals. The independent software model reconstructs regular-plane span commands from the captured bounds and render inputs, then compares every command with TP0's observed GO. `DOOM_SPAN_REPLAY` substitutes each independently generated command into its corresponding queue slot in the shipping Verilator model. That run validates pixel output and painter order under the observed execution schedule. The timing replay separately projects the cost of executing setup in hardware. It simulates neither new RTL nor changed firmware.

The timing model replaces the measured `normal_ready` through `normal_release` interval. Wall, sky, sprite, gameplay and WAD work retain baseline duration. The CPU submits a plane with 12 MMIO words and waits for completion before releasing the texture and allowing the plane data to be reused. The CPU owns SRAM during its retained code and descriptor preparation, and candidate execution occurs while it polls via MMIO. The baseline trace has zero DMA demand. Within the candidate, pixel requests take priority over setup SRAM requests. The setup path advances bounds in column order, updates a local active-row map, and charges row arithmetic and table reads. The model charges 200 cycles per frame to clear a local row cache, and an estimated 122,880 startup cycles for the 40 KiB ROM-to-SRAM sine table copy before frame 1.

Scenario constants live in `RATES` in `replay_timing.py`. The reference uses 40 descriptor-preparation cycles, 3 cycles per MMIO word, two 12-cycle polling overheads per plane, three scanner compute cycles per column, and 9 or 15 compute cycles per emitted span on a row-cache hit or miss. Shared SRAM accesses add to compute time and wait for available grants. The shipping eight-entry FIFO plus active command preserves submission order. The service model charges one texel read per pixel, one store per covered destination word, three fixed edges per command including dequeue, and 64 request/response pairs per colormap miss. It uses the shipping two-way LRU within each plane and starts each plane cold. The calibration script checks traffic and service against trace observations using real cache misses and SRAM requests. The candidate still approximates the placement of pixel and setup SRAM requests and assumes the stated compute rates.

Both pixel-only and combined setup-plus-pixel busy count elapsed clocks. Setup and pixel work overlap, so their busy counts cannot be added. A higher busy percentage can come from a shorter frame even if absolute busy clocks fall. The experiment measures frames 2–40 and supports an RTL follow-up. It establishes neither the offload's clock frequency and area nor its cycle count on other demos.

## Consecutive-plane batches

Using the same capture invocation above with the current probe, replay bounded CPU overlap.

```sh
python3 tools/span_gate/replay_overlap.py "$capture" "$receipt/intervals.csv" "$capture/overlap"
```

The default descriptor depths are 1, 2, 4 and all eligible planes in a batch. Use repeatable `--depth` options to run other configurations. Depth counts the active plane and descriptors waiting to start. The eight-entry pixel span FIFO remains separate. Depth 1 checks frame-by-frame equality with the fenced timing replay.

All eligible planes share the original painter order. Setup and pixels drain for each plane before hardware starts the next queued descriptor. The batch also drains before any sky or column path, masked rendering, the end of the plane pass, a frame boundary, or an observed zone allocation/free. The CPU replays the measured SRAM grant pattern for retained work between planes and has arbitration priority. For new descriptor preparation the model charges one CPU SRAM edge every four cycles. The batch holds each flat cache block at its original `PU_STATIC` tag until the batch drains, keeps the original release calls and clocks in order after the drain, and charges a 12-cycle pin record and 12-cycle release-list bookkeeping cost per plane. Repeated references keep the same block pinned. The allocator barriers avoid assuming the measured allocation path would be identical if additional flats stayed pinned.

The overlap summary gives the additional cycle savings relative to the fenced reference, concurrent CPU work, credit waits and final drain waits. Pixel service remains calibrated to the shipping RTL, with cold colormap cache per plane. The CPU grant mask is replayed at original inter-plane instruction timing and synthetic descriptor preparation uses the stated grant model. The experiment therefore projects service costs for a batching design rather than verifying the timing or memory safety of new firmware.

Frames 2–40 supply the scored intervals. Their raw inter-plane CPU windows contain 2,895 clocks/frame, including two long cache allocation paths. Draining before those allocator entries leaves about 1,696 concurrent CPU clocks/frame at depth 2. Depths 2, 4 and all differ by under 60 clocks/frame in the replay, a small difference given the assumed descriptor preparation and arbitration timing.

## Wall columns and mixed scheduling

Capture the same ROM and compare to the same verified receipt. These commands also regenerate the independent span and wall commands and replay them together in the shipping TP0 FIFO.

```sh
wall=build/wall_gate
python3 tools/span_gate/capture.py "$source" --output "$wall"
python3 tools/span_gate/model.py "$wall"
python3 tools/span_gate/wall_model.py "$wall"
DOOM_SPAN_REPLAY="$PWD/$wall/predicted-spans.csv" \
DOOM_WALL_REPLAY="$PWD/$wall/predicted-walls.csv" \
    python3 tools/span_gate/capture.py "$source" --output "$wall/command-replay"
python3 tools/span_gate/replay_wall.py "$wall" "$receipt/intervals.csv" "$wall/timing"
python3 tools/span_gate/replay_wall.py "$wall" "$receipt/intervals.csv" \
    "$wall/limited-pins" --pinned-kib 32 --scenario resident
python3 tools/span_gate/mixed_handoff.py "$wall" "$wall/timing" \
    --wall-timing "$wall/timing/wall_timing.csv"
```

`wall_timing.json` and `wall_timing.csv` summarize the scoring interval and each frame, respectively. `mixed_handoff.json` and `mixed_handoff.csv` compare the final regular plane to the first sprite columns with the earlier frame held fixed. The capture records allocator, CPU framebuffer routine, and fence entries throughout the benchmark. The audit verifies that the fence is the first such dependency after the final plane in all 39 scored frames. An optional archived retirement trace can cross-check these markers.

The CPU still traverses and clips walls, determines visible tiers, updates `ceilingclip`, `floorclip` and visplane bounds, and handles empty draws. The CPU publishes a run context through 12 MMIO words and sends each visible tier in four MMIO words. The descriptor includes the clipped bounds, x coordinate and tier, scale, and source or texture context. The modeled hardware unpacks bounds from descriptor registers and uses ordered setup and pixel FIFOs of eight entries each. It holds each run context until its queued descriptors have consumed it. Retained CPU work replays observed SRAM grant positions and retains priority. New CPU preparation uses the stated synthetic grant patterns. Pixel SRAM requests have priority over setup requests. The existing wall texture math and `R_GetColumn` path remain available when an asset is cold or a column's texture offset is needed for masked drawing.

The staged setup removes reciprocal, lighting and pixel dispatch work while the CPU still calculates the texture column for `R_GetColumn`. The resident setup also removes the measured texture-column math and hot per-column lookup for eligible tiers. Full texture-width pointer tables are built from the existing column offsets and previously resolved backing bases, using the following modeled costs.

- The compact directory builder spends 16 clocks per entry and 32 clocks per protected backing. It reads the column directory and a resolved backing base, adds the offset, and writes one pointer. The alternative `resident_hot_api` scenario spends the measured hot `R_GetColumn` cost per entry plus six clocks for iteration and the pointer store.
- Only already resolved resources qualify. The first-use composite remains in the original CPU path. A directory that would exceed the configured capacity, refer to a cold backing, or use a moving base falls back to staged setup. Default budgets are 16 KiB of pointer tables and 64 KiB of protected backing. DEMO1 uses 1,536 bytes of full-width pointer tables and 52,064 bytes of stable backing across four patch lumps and one composite. The model holds those buffers until the demo is done.
- The hardware reads a 16 KiB SRAM copy of the ROM tangent table, estimated at 49,152 clocks to stage. At reference rates, modeled setup charges three shared SRAM reads for a staged tier or five for a resident tier, two cycles per dependent read, and 24 compute clocks per tier. The slow scenario changes descriptor preparation, setup latency and dependent-read cost. These rates are assumptions about an eventual implementation.
- The column engine retains each observed command's grant and internal edge positions, excluding measured arbitration denials. All 27,833 column commands from frames 1–40 match three fixed clocks including dequeue, two grants per pixel, and 128 clocks on an observed colormap refill. The replay then reapplies CPU contention. Scenario differences do not assume a faster pixel datapath.

For frames 2–40 the shipping baseline is 765,506 clocks/frame. Fenced regular spans alone give 669,191. Staged wall columns alone give 682,119. Resident wall columns give 542,068 alone, or 445,752 with fenced spans. The latter has 22.30% pixel busy and 28.83% combined setup and pixel busy. Slower setup gives 454,905 clocks/frame for the mixed path. Using the hot lookup API to fill the tables gives 446,238, and limiting protected backing to 32 KiB gives 462,331 with more staged fallbacks. The scored compact table construction adds 2,080 clocks in total. Warmup includes 4,224 additional directory and pin clocks and the tangent table upload.

Serializing the same resident wall setup and pixel work per tier gives 497,302 clocks/frame in the mixed path. The matched comparison attributes about 51,550 clocks/frame to intra-wall CPU and TP0 overlap. The modeled wall pass drains before the regular-plane pass in all 39 scored frames, so removing that boundary wait saves zero clocks in this trace. Ordering sprite submissions behind the final plane gives 443,267 clocks/frame, with 22.52% pixel busy and 29.12% combined TP0 busy. The matched model saves 2,485 clocks/frame with an eight-entry sprite staging queue. It charges one clock per staged command and 24 clocks for pinning and unpinning the flat, and moves the original release behind the final fence. It preserves CPU SRAM priority and column painter order. Both schedules reach the fence idle and carry the same poll overhead. The integrated busy estimate uses the union of setup and pixel service, with queued sprite wait tracked separately. The forced sprite service matches the original busy window in every scored frame. These results use this workload's visibility, backing-buffer lifetimes, and calibrated column service under modeled descriptor timing.

## TP1 RTL command replay

Run the span and wall models above to generate `predicted-spans.csv` and
`predicted-walls.csv` in the supplied capture directory. Then replay those
descriptors and wall contexts in the standalone TP1 Verilator model.

```sh
cmake --build --preset default --target texel-pipeline-v1-sim
python3 tools/span_gate/replay_rtl.py "$wall"
```

The harness checks each accepted pixel command against the TP0-derived
reference, including destination, count, position, step, texture pointer and
colormap pointer. It uses an always-ready SRAM with next-cycle read data and
drains before reusing setup buffers. It writes build output and command tapes
under `build/targets/texel-pipeline-v1-command-replay/`. Use the indexed
benchmark receipt to compare complete frames and gameplay timing.
