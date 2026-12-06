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

- Coordinates are `[DEF x µm, DEF y µm, height]`; the die is 250 × 250 µm.
- Heights above metal1 (0.37 µm) scale with `spacing`. Use spacing 1 for true
  proportions from far away, 4 for gate-level glides at height ~1, 6–8 to fly
  between upper metal layers. Ease spacing between keys; never jump it near the
  camera or the stack moves through the lens.
- Near-vertical views are fine; the up vector is corrected automatically.
- Check every close pass with stills: wide wires and vias can fill the frame.

## Honesty

Captions must match what the trace shows at that moment. Retire timing: reset
releases at tick 2, `addi r1, r0, 7` retires at tick 17, `add r2, r1, r1` at 27,
then `addi r0`, `jalr` and `jal` at 37, 47 and 67. The second reset is at tick 90.
The wiring and metal1 are real layout; the transistor layer is representative.
