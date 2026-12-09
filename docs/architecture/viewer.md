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

Later modes (die with pad ring, wafer, subsystems, IO) register in
[modes.js](../../tools/viewer/modes.js). The layout model already keeps each macro's LEF `CLASS`
(`layout.macroClass`) and its `OBS` shapes (`layout.obstructions`). `layoutAnchor` resolves names
such as `pin:tx`, `cell:<instance>` or `pad:<instance>` to bounds.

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
`viewer.circuit-activity` the compilers and film packaging. `node tests/viewer/activity.mjs cmake --video`
also opens the app on a bundle ZIP in headless Chrome, attaches a clip, scrubs it and exports video.
