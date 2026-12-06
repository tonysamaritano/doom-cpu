# Routed circuit activity and video clips

Build the base CPU arithmetic example from the default Ninja/Clang preset:

```sh
cmake --preset default
cmake --build --preset default --target core-activity
cmake --build --preset default --target core-activity-clip
```

Open `build/targets/core-activity/program.html` from disk. The self-contained player has play/pause, frame stepping, scrubbing and a shot selector. Click a wire for its bit value and connected DEF terminals. The MP4 in the same directory uses 1920×1080 H.264, YUV 4:2:0, and no audio track. It is suitable for adding narration in a video editor. Frame rate comes from the edit.

The first build uses the existing RD32I Nangate45 route, Yosys, and Verilator targets. Composition uses Node.js 20+ and unzip. Video export additionally uses FFmpeg with libx264 and a local Chromium executable. On macOS the exporter uses the standard Google Chrome application path; elsewhere it runs `chromium`. Set `CHROME` to override either. Opening a compiled player needs only a modern browser. For 3D playback, open the matching extracted DEF and LEFs in `tools/html/index.html`, expand **Circuit activity**, and select the compiled clip HTML. The viewer verifies the DEF and LEF digests before enabling the timeline. Use the layer and camera controls during playback. An incompatible clip leaves the open scene available.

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

## Die film

`die-film` renders the routed RD32I core in the 3D viewer scene with every routed signal net animated from the same gate-level capture. `die-film-video` encodes it at 1920×1080, 30 fps, using the host GPU through headless Chrome.

```sh
cmake --build --preset default --target die-film-video
```

The film target has three steps:

1. [bake.mjs](../../tools/film/bake.mjs) reads the DEF connectivity and LEF pin directions. Nets traced in the VCD take their simulated values. A net that clock-tree synthesis or the router inserted after mapping has no VCD declaration. When a buffer or inverter drives such a net, the net inherits that cell's input value. All 9,960 routed signal nets are animated: 11,445 traced nets and 145 derived through buffers. The bake also extracts the reset, fetch, retirement and writeback readouts that the on-screen display shows.
2. [build.mjs](../../tools/film/build.mjs) packs the viewer, the layout, the baked activity and an edit into one HTML page. Open it in a browser to preview. Space pauses and the arrow keys step. Add `#t=15&pause` to the URL to open on a given second.
3. [film.js](../../tools/film/film.js) adds an additive glow copy of each animated wire, via and driving cell. A net at one glows teal. A transition flashes gold, or blue on the clock tree, and decays over a few trace ticks. The camera, layer spacing, viewer shading mode, power ramp and bloom follow the keys in [silicon.json](../../tools/film/silicon.json). A piecewise map converts film seconds to trace ticks. Each frame is a pure function of its index, so the preview and the export match.

Camera positions are DEF microns, with the third coordinate as height in viewer units. Layer heights scale with `spacing`. At `spacing` 8, metal4 sits about 6.5 units up and metal5 about 11, so a camera at height 9 flies between them. For the exporter, `FRAMES=0,300 node tools/activity/export.mjs page.html out/` writes PNG stills instead of a video.
