# Physical viewer

`tools/viewer/` is the one viewer for routed layouts. The interactive app, the die films and the
offline compilers run the same scripts. [modules.js](../../tools/viewer/modules.js) lists them once,
in load order. `index.html` loads them, `tools/film/build.mjs` inlines them into a film page, and
[node.cjs](../../tools/viewer/node.cjs) evaluates the model scripts in Node.

## Open a layout

Serve the repository root (`python3 -m http.server 8765`) and open
`http://localhost:8765/tools/viewer/index.html`. Choose a physical bundle ZIP, such as
`build/targets/risc-doom-core-nangate45/risc-doom-core-nangate45-viewer.zip`, or a DEF with its LEFs.
Optionally choose activity: a film bake (`build/targets/film/activity-*.json`) or a compiled 2D clip.
A link can open files from the server directly:
`index.html#bundle=/build/targets/risc-doom-core-nangate45/risc-doom-core-nangate45-viewer.zip&activity=<url>&mode=stack&layered`.

## Modes

A mode is a preset over the shared modules: the look (material and passes), post-processing,
the starting lens and the overlays. It owns no geometry or activity, so switching keeps the
layout, the activity and the selection.

| Mode | Look |
|---|---|
| Silicon | The micrograph: thin-film colour per metal layer, cells as blocks showing their metal1 pins, the die. |
| Stack | The film's cross-section: tapered copper, the dielectric medium, the inferred front end, bloom. |
| Die | The placed pads, bond windows, seal and top-metal art. SRAM and pad interiors and the passivation finish are illustrative. |
| Wafer | A stylized 300 mm wafer patterned with the open die. Zoom at its centre to move from repeated exposures to live layout geometry. |
| Subsystems | Hierarchy and register connectivity assign colours. The slider separates the groups vertically. |
| I/O | Choose a signal or supply pad to inspect its bond pad and connected metal. Signal probes show recorded levels and neighbouring drivers and loads. |
| Cycles | A trace cursor drives the waveform strip, pipeline occupancy, switching light and directional pulses along real routes. Pulse speed illustrates connectivity. |
| Power-up | Replay or scrub an illustrated supply ramp from the placed pads, reset release, clock-buffer depth and the first observed fetch. |

## Direct a camera tour

Build `film-tour` to render the padded chip. The shot selects its capture with
`"design": "rd32imd-tp1-chip"`. Its camera keys select modes and set `explode`, `io` and
`progress`. The shared clock maps the camera and waveform to the same trace tick.
The matching activity file for the interactive viewer is
`build/targets/rd32imd-tp1-chip-activity/activity.json`. The trace covers 40 cycles from reset through an SRAM round trip and UART TX.
The chip strip shows accepted fetches, candidates at the decode input before
redirect qualification, and valid/PC observations for execute, memory and commit.
The SRAM waveform uses actual bank enables and write pins. The core capture also
exposes the retirement interface. Build `rd32imd-tp1-chip-activity` for a verified
`build/targets/rd32imd-tp1-chip-activity/activity.json` to load into the viewer.

Each padded chip build writes `viewer-anchors.json` beside the bundle. Its bounds
are DEF microns and its digest identifies the ZIP. Use an anchor such as `pad:tx`,
`pin:clk`, `macro:sram0`, `art:doom` or `subsystem:execute` with `distance` in
microns and `azimuth` and `elevation` in degrees. Optional `targetHeight` raises
the look point for an exploded view. Absolute `pos` and `look` keys remain supported.
The tour uses a logarithmic pull-back between poses on the same target.

```sh
cmake --build --preset default --target film-tour
node tools/viewer/stills.mjs build/targets/film/tour.html build/film/tour.png 45,105,150,255,345,435,495,570,825
```

## Modules

| Module | Role |
|---|---|
| `layout.js` | DEF/LEF parser. Cut widths, macro classes, obstructions. |
| `bundle.js` | ZIP reader for the browser (DecompressionStream) and, through `node.cjs`, for Node (zlib). |
| `stack.js` | The layer table: world mapping, height exaggeration (`liftY`, `slab`), via cuts, micrograph finishes. |
| `scene/specs.js` | Per-instance specs of wires, vias, pins, cell metal1, front end and footprints. |
| `scene/frontend.js` | The representative front end inferred from each cell's metal1. |
| `scene/shading.js`, `scene/passes.js` | The stack look's uniforms, GLSL and instanced passes. |
| `scene/micrograph.js` | The micrograph material over the same wire and via specs. |
| `scene/silicon.js` | Builds either look over one scene model and shared owner tables. |
| `activity.js` | One activity model (film bake or 2D clip) and the painters for each look. |
| `post.js` | Bloom, highlight roll-off, vignette, fade and grain. |
| `timeline.js` | Shot resolution, frame-to-tick mapping, the one frame loop, transport, `window.circuitClip`. |
| `camera/` | Keyframed shot cameras, the orbit/orthographic camera, free flight for directing. |
| `overlay/` | The film HUD and the pin labels. |
| `pick.js` | Cell picking against the layout, for any mode. |

## Coordinates

World x follows DEF x and world z runs against DEF y, both centred on the die. World y is height
in microns. Above metal1, heights scale by the layer height (`spacing` in shots): every layer's
mid-plane moves up and its thickness stays.

## Verification

`viewer.def-lef` checks the parser, `viewer.model` the bundle reader, layer table and specs, and
`viewer.signal-modes` checks group bounds, I/O selection and routed pulse distances.
`viewer.circuit-activity` checks the compilers and film packaging. `node tests/viewer/activity.mjs cmake --video`
also opens the app on a bundle ZIP in headless Chrome, attaches a clip, scrubs it and exports video.
