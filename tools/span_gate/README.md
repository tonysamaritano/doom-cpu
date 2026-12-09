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
