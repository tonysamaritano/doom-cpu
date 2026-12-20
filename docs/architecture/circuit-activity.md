# Routed circuit activity and video clips

Build the base CPU arithmetic example from the default Ninja/Clang preset:

```sh
cmake --preset default
cmake --build --preset default --target core-activity
cmake --build --preset default --target core-activity-clip
```

Open `build/targets/core-activity/program.html` from disk. The self-contained player has play/pause, frame stepping, scrubbing and a shot selector. Click a wire for its bit value and connected DEF terminals. The MP4 in the same directory uses 1920×1080 H.264, YUV 4:2:0, and no audio track. It is suitable for adding narration in a video editor. Frame rate comes from the edit.

The first build uses the existing RD32I Nangate45 route, Yosys, and Verilator targets. Composition uses Node.js 20+. Video export additionally uses FFmpeg with libx264 and a local Chromium executable. On macOS the exporter uses the standard Google Chrome application path; elsewhere it runs `chromium`. Set `CHROME` to override either. Opening a compiled player needs only a modern browser. For 3D playback, serve the repository root and open the physical bundle ZIP in [the viewer](../../tools/viewer/index.html) (see [viewer.md](viewer.md)), then select the compiled clip HTML, or a film bake JSON, as its activity. The viewer verifies the DEF and LEF digests of a clip before enabling the timeline. Use the layer and camera controls during playback. An incompatible clip leaves the open scene available.

## From execution to pixels

1. The physical target supplies the verified viewer ZIP and physical-provenance report. Capture checks the mapped Verilog, Liberty and every packaged geometry file against that report. It generates functional cell models from the same Liberty and simulates the mapped netlist with the directed core program regression. Passing the program's architectural checks is a prerequisite for publishing the VCD. Both clock phases are sampled.
2. The clip compiler uses the physical viewer's DEF/LEF parser. It matches digital VCD declarations in one explicit scope to routed DEF net names, preserving declared vector order. For synthesis-split buses, a selection such as `execute.lhs[31:0]` assembles the individually named scalar traces in that order. An entirely unmapped selection fails the build. The player reports how many bits have routable geometry for partially mapped buses.
3. The player samples each signal at the specified trace tick. Bright wires carry one, dim wires carry zero and dashed wires carry X or Z. A gold outline marks bits that transitioned since the preceding sampled tick. Driver dots and terminal squares come from DEF connectivity and LEF direction. Cell markers use placed footprint centers; top-level markers use DEF pin positions. The view projects routing layers onto the die plane. Coincident routes can be inspected together.
4. A composition consists of ordered shots. Each specifies a trace interval, frame duration, selected signals and optionally a physical crop. Interactive playback and video encoding call the same frame function. A capture receipt binds the VCD to the routed package by hash. The compiled page embeds source hashes so a subsequent edit can pin those inputs.

These are logical samples from a functional gate simulation. A transition changes the entire corresponding net at the sampled tick. Neither interconnect propagation nor analog voltages are simulated. Clock-tree or routing-only nets without a matching VCD declaration have no inferred activity. The demo uses a nominal 1 ns per trace tick to order its two samples per clock; the video timescale and routed timing closure are independent.

## Compose a clip

Open **Compose an edit**, optionally Shift-drag on the die to frame a region, move to the first frame, select **Mark in**, scrub to the last frame of that shot, and append the range. Append additional ranges in the desired screening order, then save the edit JSON. The saved edit pins the source digests and records the exact tick for each selected frame. Remove the optional `ticks` array to retime a saved cut using its endpoints and frame count. To add signals, change the framing, or slow a segment, edit the JSON directly. The tracked example is [program.json](../../tools/activity/program.json).

From the repository root, compile a saved edit and render it:

```sh
d=build/targets/core-activity
bundle=build/targets/risc-doom-core-nangate45/risc-doom-core-nangate45-viewer.zip
node tools/activity/compose.mjs "$bundle" "$d/capture.vcd" my-edit.json "$d/my-cut.html" "$d/capture-source.json"
node tools/activity/export.mjs "$d/my-cut.html" "$d/my-cut.mp4"
```

The compiler also accepts another physical viewer ZIP, digital VCD and edit; the capture receipt argument is optional for externally produced traces. The caller then owns the correspondence between the simulated and physical designs. The design name, scope, selected nets and available trace range are checked in either case. The supported importer reads Verilator-style digital scalar and binary vector changes; four-state values, aliases and ascending or descending declarations are supported.

A shot's `from` and `to` are inclusive VCD ticks. Its `frames` is a positive integer. A 60-frame shot takes two seconds at 30 fps. One frame samples the start tick. An equal start and end produces a hold. The optional `view: [xmin, ymin, xmax, ymax]` is in DEF microns. Shot titles, displayed bus values and circuit geometry render into the MP4; playback controls stay outside the frame.

## Cost and verification

The compiler reads geometry once per compilation, streams VCD input, retains transitions only for requested signals through the last requested tick, and embeds only selected routes plus placed-cell footprints. Per-shot geometry is cached and frame seeking uses binary search over signal transitions. Compilation still holds the parsed DEF in memory. Movie encoding processes one frame at a time. Re-editing the shot JSON reuses the capture and route; only new physical inputs require a new verified capture.

`viewer.circuit-activity` exercises composition from a physical ZIP and VCD including coordinate and driver checks, sparse routing, vector order, four-state values, source mismatch and preservation of a previous output. Run the optional media smoke check with `node tests/viewer/activity.mjs cmake --video` on a host with Chromium, ffmpeg and ffprobe. It opens the physical viewer, attaches the clip, scrubs it, rejects a wrong geometry digest, and checks the encoded video stream.

## Packaged chip captures

`cmake --build --preset default --target doom-video-activity` builds verified activity for all five routed chips and the TP1 column. Build one capture by its individual target:

| Target | Program | VCD ticks |
|---|---|---|
| `rd32i-rev1-chip-activity` | SRAM store, load and UART | 0–79 |
| `rd32im-unoptimized-chip-activity` | SRAM store, load and UART | 0–79 |
| `rd32imd-unoptimized-chip-activity` | SRAM store, load and UART | 0–79 |
| `rd32imd-optimized-chip-activity` | SRAM store, load and UART | 0–79 |
| `rd32imd-tp1-chip-activity` | SRAM store, load and UART | 0–79 |
| `rd32imd-tp1-chip-column-activity` | TP1 renders a 16-pixel column, then the CPU checks the last pixel and sends a byte over UART | 0–639 |

Each target writes `capture.vcd`, `capture.log`, `capture-source.json`, and `activity.json` under `build/targets/<target>/`. The capture uses the packaged chip's mapped netlist and the functional pad and SRAM models. The test verifies the scope readouts against the VCD, and checks all sixteen texels and pixel writes for the column. A film shot's `design` can select any of these captures by dropping `-activity` from the target name. Specify a `trace` window within the capture's tick range.

A package activity's `readouts` contains each VCD signal pad by port name, such as `rom_data[31]`, including pads whose DEF net has no routed segments. `ram_ce:<instance>` reports a hard SRAM's active-high chip enable under the unescaped DEF instance name. Both use `{initial, events}` with event ticks relative to `from`. On TP1, `texel_active` reflects the pixel engine's active state. `texel_read` qualifies the returned source texel byte in `texel_data`. `pixel_write` qualifies the accepted pixel store, `pixel_address` is its byte address and `pixel_data` is its byte value. Sample the tick before a rising clock edge to count transfers, including transfers on consecutive cycles.

## Die films

Each JSON file in [tools/film/shots/](../../tools/film/shots/) is a shot. It renders the routed RD32I core with every routed signal net animated from the same gate-level capture. CMake registers two targets per shot:

| Target | Output |
|---|---|
| `film-<shot>` | `build/targets/film/<shot>.html`, a self-contained page with a director mode |
| `film-<shot>-video` | `build/targets/film/<shot>.mp4`, 1920×1080, encoded on the host GPU through headless Chrome |

`die-film` and `die-film-video` are aliases for the `silicon` shot.

```sh
cmake --build --preset default --target film-silicon-video
```

### Make a new clip

1. Copy [clock-tree.json](../../tools/film/shots/clock-tree.json) to `tools/film/shots/<name>.json`. Reconfigure, or let the build reconfigure itself, and the targets appear.
2. Build `film-<name>`. Serve the repository root (`python3 -m http.server 8765 --bind 127.0.0.1`, or the `film` launch configuration) and open `http://localhost:8765/build/targets/film/<name>.html#edit=/tools/film/shots/<name>.json`. With `#edit`, a page refresh reloads the shot without a rebuild.
3. Direct the camera. Space plays, the arrow keys step (Shift steps one second), and Home rewinds. Press C for a free camera. Drag to look, WASD to fly, Q and E to move down and up, and the wheel to set speed. Press K to record a camera key at the current time. The key goes to the panel and the clipboard, ready to paste into `camera`. Add `&t=12&pause` to open on a given second.
4. Review stills before encoding: `FRAMES=300,450 CHROME_GPU=1 node tools/activity/export.mjs build/targets/film/<name>.html out/` writes PNGs for those frame numbers. Then build `film-<name>-video`.

### Shot format

A shot overrides [defaults.json](../../tools/film/defaults.json). Nested objects merge and arrays replace. The film defaults hold frame size, the program listing for retire captions, and the baked `trace` window. Films and the interactive Stack mode share the palette, glow decay, bloom and material finish in [render-defaults.js](../../tools/viewer/render-defaults.js). A shot needs only these keys:

- `duration`: length in seconds.
- `time`: `[second, tick]` or `[second, cue]` pairs. Film time maps piecewise linearly to offsets from `trace.from`. The cycle display uses absolute capture ticks. One clock cycle is two ticks. Reset releases at tick 2. The first program asserts writeback at ticks 17 and 27. The core commits the two results on rising edges 19 and 29.
- `camera`: keys at time `t`. [shot-keys.md](shot-keys.md) lists every key with its range and default; a shot with an unknown key or an out-of-range value fails to build. Positions are `pos` and `look` (`[DEF x µm, DEF y µm, height]`) or an `anchor` with `distance`, `azimuth` and `elevation`. Each property is interpolated across only the keys that set it. Between two posed keys the camera follows an optimal zoom-and-pan path: distance changes exponentially and the target pans at a constant on-screen speed. A run of keys marked `through: true` is one continuous flight that does not stop at its middle keys; the runtime times them from a single ease-in, cruise and ease-out profile. Other positions use Catmull-Rom splines. [director.mjs](../../tools/film/director.mjs) writes these keys from code, and [review.mjs](../../tools/film/review.mjs) checks a shot's motion and renders a contact sheet before export.

Subsystem shots can also use the following fields:
- `mode` with `dissolve` (seconds) crossfades from the previous mode.
- `explode` (0–1) lifts each subsystem onto its own layer.
- `live` (0–1) mixes the recorded switching into the viewer's subsystem colours.
- `labels` entries with `groups` are redline callouts: `{from, to, text, tag, groups, emphasis}`. A callout hangs from the densest patch of its subsystems at their exploded height, shows the measured cell count and dims the other subsystems while it is up.
- `voiceover` records the planned lines from [story.mjs](../../tools/film/story.mjs). The film never draws it.

The Archivo and JetBrains Mono faces in `tools/viewer/fonts/` are inlined into every film page.

A time key can anchor an editorial beat to a committed write. For example, `[25.5, {"firstWrite":{"pc":4,"rd":2,"data":14}}]` places the first matching write within the capture window at 25.5 seconds. Both the director and packager resolve the cue from the same retirement records. A missing write fails shot resolution. Numeric tick keys remain available for camera pacing.

The optional keys are `titles`, `captions`, `credits`, `readouts` (the time window for the cycle, fetch and retire display) and `trace`. Keep captions true to the trace: the readouts come from the simulated core, not from the shot.

### Pipeline stages

Every bake records the pipeline stage of each routed cell and net, and the instruction in each stage on every clock. The [pipeline](../../tools/film/shots/pipeline.json) shot uses them to show the five stages on the die, follow one instruction through them, and then show the pipeline full.

[stages.mjs](../../tools/film/stages.mjs) recovers the stages from the flattened netlist. Synthesis renames cells, but the pipeline registers keep their RTL net names. Each flip-flop joins the stage its register feeds: `fetch.*` is fetch, `d_pc` and the buffered word are decode, `execute.*` and `x_*` are execute, `m_*` and `memory.*` are memory, and `commit.*` is write back. The register file's storage is its own group. Combinational logic joins the stage whose registers it computes. A breadth-first walk runs back from every register input. A gate reached from two stages at the same depth stays neutral. This covers hazard, stall and forwarding control. A net belongs to the stage of its driver. On the routed RD32I core, every one of the 1,671 flip-flops matches a register rule. 283 cells stay neutral, 154 of them clock buffers.

Stage occupancy comes from the pipeline registers just before each rising edge. Execute, memory and write back read `x_valid` with `execute.pc`, `m_valid` with `m_pc`, and `commit.valid` with `retire_pc`. Fetch holds an accepted instruction-memory address until its response. A response hands `d_pc` to decode. A redirect makes the fetch unit drop a stale response, and that flag has no named net. A decoded word therefore counts only if it reaches the ID/EX register. The capture's first program fetches from a slow memory, so one instruction moves through the stages at a time. After the reset at tick 90, a one-cycle memory fills the pipeline. Ticks 101 to 105 have five instructions in flight.

Stage keys interpolate like other camera properties. Arrays hold seven values: fetch, decode, execute, memory, write back, register file and everything else, including the clock tree.

- `focus`: visibility per stage. It scales a stage's surfaces and light. A value under 0.01 removes the stage.
- `lift`: height per stage in scene units. Distinct lifts give an exploded view of the stages.
- `tint` (0–1): switching and held light take the stage colours from `render-defaults.js` instead of gold and teal.
- `wash`: a steady glow in the stage colour, which paints each region.
- `surface`: the brightness of bare metal and silicon. Lower it so stage light reads.
- `grid`: visibility of power straps and fill metal. It defaults to the last `focus` value.

`strip` lists the time windows for the pipeline strip, five slots read from the occupancy records. A word slides to the next slot on the clock edge that moves it. A committed write rises out of write back. `labels` attach text to a stage: `{from, to, stage, text, sub, at, side, rise}`. A label hangs from the densest patch of the stage's cells. The `at` key overrides that anchor with `[DEF x, DEF y]`. `captionY` moves the caption line.

Heights are in microns above the substrate, with metal1 at 0.37 µm. Above metal1, heights scale with `spacing`. At `spacing` 1 the stack is true to the LEF. At `spacing` 4, a camera at height 1 glides just over the transistors under the metal1 pins and vias. At 8, metal4 and metal5 sit far enough apart to fly between them.

### Rendering

The viewer's stack mode ([scene/silicon.js](../../tools/viewer/scene/silicon.js)) builds the die from the routed DEF and the LEFs. The scene contains these elements:

- Wires have tapered sidewalls, edge roughness and grain. They sit in a dielectric volume, and fog accumulates over the real micron path length through it.
- Vias are tapered cuts sized per layer.
- The standard cells' metal1 shapes are drawn from the LEF.
- The front end follows the structures that 45 nm cross-sections and delayered plan views show. Silicided diffusion islands sit in dark trench oxide over the wells. Polysilicon gates stand 100 nm tall, 50 nm wide, with flared nitride spacers and silicided tops. Tapered tungsten plugs rise from the diffusion and gate pads to metal1. The library abstract has no front-end layers, so each cell's front end is inferred from its metal1 pin shapes. The generator omits obstruction shapes. A vertical metal1 run over a diffusion band lands on source and drain contacts. A pin pad between the bands lands on a gate contact, with a poly strap to the nearest gate. Gates sit between neighbouring contact columns at the 0.19 µm contacted pitch. Fillers have no front end.
- Rows are 1.4 µm tall. Along a row boundary, a 0.3 µm corridor under the shared power rail holds no plugs, so a camera at height 0.25 can fly through the contact level.

A net at one holds a faint teal level. A transition flashes gold, or blue on the clock tree, and the filament at the wire's center flashes brightest. Driving cells flash along their gate lines and contact plugs. [film.js](../../tools/viewer/film.js) plays that mode along the shot with the shared activity painter, bloom ([post.js](../../tools/viewer/post.js)), HUD and director. Each frame is a pure function of its index, so preview and export match.

[bake.mjs](../../tools/film/bake.mjs) uses the shared layout parser and streaming VCD reader. It writes `doom-cpu.film-activity.v3`, which adds stages and occupancy to the earlier records. Project targets check the capture receipt before baking; the packager checks the exact bundle digest and tick window before publishing. Binary film bakes reject unknown mapped values. Nets traced in the VCD take their simulated values. A net that clock-tree synthesis or the router inserted after mapping has no VCD declaration. When a buffer or inverter drives such a net, the net inherits that cell's input value. The reviewed RD32I capture covers all 9,960 routed signal nets. The larger traced count in the build log also includes nets without regular routed wire. Shots with the same `trace` window share one bake.
