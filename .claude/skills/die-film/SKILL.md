---
name: die-film
description: Make or change a die-film clip of the routed RD32I core running (camera fly-throughs of the 3D silicon with gate-level activity). Use for any new video shot, camera move, film look change, or rendered MP4/stills of the die.
---

# Die film clips

A clip is one JSON shot in `tools/film/shots/<name>.json`. CMake turns it into
`film-<name>` (HTML page with a director) and `film-<name>-video` (MP4). Read the
"Die films" section of `docs/architecture/circuit-activity.md` for the shot format.

## Workflow

1. Start from `tools/film/shots/clock-tree.json` (short) or `silicon.json` (the
   full film). Shared look, palette and trace window live in
   `tools/film/defaults.json`; override only what the shot needs.
2. Configure (`cmake --preset default`) and build `film-<name>`. The first build
   runs the gate-level capture and bake, which takes a few minutes.
3. Preview: start the `film` launch configuration (repo root on port 8765) and
   open `http://localhost:8765/build/targets/film/<name>.html#edit=/tools/film/shots/<name>.json&t=<sec>&pause`.
   Refreshing reloads the shot. Use C to fly and K to record camera keys.
4. Review stills before any full render:
   `FRAMES=a,b,c CHROME_GPU=1 node tools/activity/export.mjs build/targets/film/<name>.html build/film/stills/`
   and tile them with ffmpeg (`tile=2x3`) to judge a whole sequence at once.
5. Build `film-<name>-video`. For a phone copy, re-encode under 30 MiB
   (`ffmpeg -i in.mp4 -vf scale=1280:-2 -c:v libx264 -crf 24 -preset slow -movflags +faststart out.mp4`).

## Camera rules of thumb

- Coordinates are `[DEF x µm, DEF y µm, height]`; the bare core is 250 × 250 µm and the padded chip is 800 × 800 µm.
- Heights above metal1 (0.37 µm) scale with `spacing`. Use spacing 1 for true
  proportions from far away, 4 for gate-level glides at height ~1, 6–8 to fly
  between upper metal layers. Ease spacing between keys; never jump it near the
  camera or the stack moves through the lens.
- Fly through the transistor contact level along a row boundary (DEF y a
  multiple of 1.4) at height ~0.25. That corridor has no plugs.
- `strip` delayers: 0.36 etches everything above the gate level for a
  plan view of the transistors. Ramp it from ~12 down to 0.36 to etch layer
  by layer, and back up to re-deposit. To find a busy patch for the reveal,
  rank cells by toggles from the baked activity in the shot's tick window.
- Near-vertical views are fine; the up vector is corrected automatically.
- Check every close pass with stills: wide wires and vias can fill the frame.

## Pipeline stages

Start from `shots/pipeline.json` for anything about the five stages. Stage keys
(`focus`, `lift`, `tint`, `wash`, `surface`, `grid`) are documented in the
"Pipeline stages" section of `circuit-activity.md`. What works:

- Lower `surface` (0.3–0.45) and raise `wash` so stage colour beats copper.
  Drop `grid` to ~0.05–0.1 so the power lattice doesn't cover the regions.
- An exploded stack reads best seen low and wide, with lifts of 45 scene units
  per stage at `spacing` 2. Fetch goes on top and write back at the bottom.
- To follow an instruction, hold the camera and move `focus`. Moving between
  layers is confusing. Read when each stage is busy from the bake's `pipeline`
  records, and time labels to those windows.
- Put labels at explicit `at` points with `side` and `rise` so they don't
  collide with each other, the caption or the strip.

## Honesty

Captions must match what the trace shows at that moment. Retire timing: reset
releases at tick 2. The first writes become valid at ticks 17 and 27 and commit
at ticks 19 and 29. Use a `firstWrite` time key for a narrated register write;
the shot resolver gets its tick from the bake. The second reset is at tick 90.
The wiring and metal1 are real layout. The front end is inferred from each cell's metal1 and is representative.

## Directing the padded chip

Build `film-tour` for the chip example. Its `design` field selects the padded
chip capture. Read `build/targets/rd32imd-tp1-chip-nangate45/viewer-anchors.json`
for camera targets and DEF bounds in microns. A key such as
`{"t":3,"anchor":"pad:tx","distance":430,"elevation":65,"azimuth":25}`
aims at the centre of that pad. Angles are degrees. Zero azimuth places the
camera south of the target. Elevation is measured from the die plane.
Between two posed keys (anchored, or `distance` set) the camera zooms
exponentially and pans at a constant on-screen speed, so a gate-to-chip move
gives every factor of ten the same time.

## Scripted shots across scales

Write long moves with [director.mjs](../../../tools/film/director.mjs) rather
than by hand. `mark(anchor, {distance, azimuth, elevation, ...scene values})`
frames a target; a `Shot` chains `open`, `hold`, `move` (eased stop to stop),
`fly([marks], seconds)` (one continuous move through every mark: it eases
out of the start, keeps a steady pace through the marks, eases into the last),
`push`/`pull`, `orbitBy`, `crane` and `cut`; `cue(t, values)` keys scene values
at a time of its own, apart from the camera moves. Scene values on a mark (spacing,
fov, strip, ...) follow the camera along a flight. In shot JSON a flight is
keys marked `through: true`. Their times are placeholders that the runtime
replaces. `ramp` on the first key sets each end's share of the easing.
[gate-to-chip.mjs](../../../tools/film/scripts/gate-to-chip.mjs) shows the
pattern. It finds the busiest gate in a bake, etches the metal off it (strip
12 → 0.36 on the framings, so the etch follows the camera), holds on the lit
transistors, re-deposits during the pull-back and flies out to the whole chip.
Frame the exposed gate from about 8 µm so the whole cell and its unlit
neighbours are in shot.

Run `node tools/film/review.mjs viewer.zip shot.json` before rendering. It lists
where each key lands, then reports per-frame zoom, pan and turn with peak and
jolt, and flags moves that are too fast or not smooth. Hard cuts read as jolts.
`--gates activity.json` ranks gates to land on. `--sheet out.png --activity
activity.json` renders a contact sheet. Clip planes are fitted to the die every
frame, so close passes and full-chip frames keep full depth precision.

Set `mode` on a camera key to cut between silicon, stack, subsystems, io,
cycle, power-up, die and wafer. Set `io` to a pad or pin anchor. Animate
`explode` and `progress` from zero to one for subsystem separation and
illustrated power propagation. The trace time keys still control playback.
Create a review sheet with
`node tools/viewer/stills.mjs build/targets/film/tour.html build/film/tour.png 45,105,150,255,345,435,495,570,825`.

## The die beside a title

`screen` on any camera key or mark places the target across the frame (-1
left edge, 0 centre, 1 right edge) by shifting the lens, so the die keeps
its perspective on either side and leaves room for title type. It eases like
any scene value, so a dive can recentre as the die fills the frame.
`depth(layout, target, level, framing)` in `director.mjs` makes a mark at any
depth: `"die"` (0, the whole die), `"block"`, `"cell"`, `"transistor"` (1)
or a number between. Zoom is exponential in depth. From cell depth down the
mark switches to the stack view (only it etches) with a dissolve, and the
metal strips away toward the transistors. See
[die-side.mjs](../../../tools/film/scripts/die-side.mjs): right third → the
busiest gate's transistors → left third, in Die mode.

## Story shots with voice-over

[rd32i-intro.mjs](../../../tools/film/scripts/rd32i-intro.mjs) is the pattern:
die mode dissolves into subsystems, the stack explodes, the five stages are
called out one at a time, then the stack runs the trace.

- Voice-over is planned with [story.mjs](../../../tools/film/story.mjs).
  `vo.line(id, text, at)` estimates each line from its spoken words. Place every
  move, cue and callout relative to `vo.start`/`vo.end`. Never draw dialogue on
  screen and never add audio. When the read is recorded, write
  `{ "<id>": { "start": s, "end": s } }` and pass it as the script's timing
  file. Every beat then refits to the real read.
- A mode key with `dissolve: seconds` blends from the previous mode.
- Subsystems keep the viewer's colours. Shots and the viewer share one
  path: `signalViews` paints, `applyModeFinish` sets the signal-mode finish,
  and `subsystemLayers` places exploded layers. Extend those, never a
  film-only copy. `shot.callout(text, groups, from, to, { tag })` draws a
  Tony Builds Things redline (`~/repos/tonybuildsthings`). It shows a tomato
  dot on the subsystem at its exploded height and a leader to the margin. The
  tag is JetBrains Mono 600 with the measured cell count, and the name is
  Archivo ExtraCondensed Black. While a callout is up its subsystem brightens
  and the rest step back. Show one callout at a time. `color: "subsystem"`
  sets the name in its stage's chip colour (the legend's); a CSS colour or
  `[r, g, b]` sets any other.
- Iterate with low-res renders (`--preview` writes 960×540; the overlays
  scale). Render 1080p only for a final. Delete review MP4s when done.
- `live` (0–1) fades the recorded switching into the subsystems view, mixed
  as in the viewer's Cycles mode.
- Scene values carry from one framing to the next. A cue overrides the carried
  copies after it. `mode`, `io` and `dissolve` apply once.

## Multi-chip lineups and comparisons

A lineup shot (`kind: "lineup"`, runtime `tools/viewer/lineup.js`) places
several chips on a turntable, each a camera-facing sprite of the viewer's own
render of that chip (die or subsystems mode). Two chips can then lift out
into a side-by-side comparison in the same continuous shot. Script it with
`Lineup` in `tools/film/director.mjs`; see `tools/film/scripts/coming-up.mjs`.

- `chip(id, { name, bundle, color, fps, die, redact: ["name", "stats", "fps"], view })`.
  Cards are centred under each die: the measured stats (cells, die area),
  then the name and `fps` in signal green on one row. Card size follows
  the ring `card` key (1 in the comparison), never the die. Each field
  pixelates on its own; key `redactName`, `redactStats` or `redactFps`
  toward 0 to reveal it. `die: [w, h]` (µm) simulates a die size. Dies are
  drawn true to scale against each other, and each sprite is framed to its
  die.
- `ring(t, {...})` keys: `spin` in degrees (chip i sits at spin + 360·i/n,
  with 0 facing the camera), `radius`, `tilt`, `distance`, `scale`, `lift`,
  `compare` (0 ring, 1 lifted), `callout`, `fade`. Values carry forward.
- `view(id, t, {...})` keys: `mode` (+ `dissolve`), `azimuth`, `elevation`,
  `distance` (die spans), `explode`, `emphasis`, `select`, `redactName`,
  `redactStats`.
- `compare([from, to], { highlight })`. `"auto"` picks the logic subsystem
  that grew most (`subsystemDeltas`, `improvedSubsystem` in `groups.js`). The
  callout shows its measured cell change.
- Build with `node tools/film/build.mjs lineup.json out.html`. Chips that share
  a bundle share one scene, so stand-in lineups stay small.
- The five video chips: `node tools/film/scripts/coming-up.mjs shot.json
  --targets <repo>/build/targets [--compare a,b] --preview`. Each chip reads
  its routed `<target>-viewer.zip` (built by `doom-video-layouts`). Chip ids
  are `rd32i`, `rd32im`, `rd32imd`, `rd32imd-opt` and `rd32imd-tp1`. The
  comparison keeps the sides the pair had on the ring, and the callout runs
  to the improved chip's outer margin.

