// One continuous shot from the busiest gate in a bake out to the whole chip.
//
//   node tools/film/scripts/gate-to-chip.mjs viewer.zip activity.json shot.json
//
// The gate comes from the bake, so the script fits any routed design and trace
// window. Review the result with tools/film/review.mjs, then build it with
// tools/film/build.mjs (or copy it into tools/film/shots/ for a CMake target).
import { readFile } from "node:fs/promises";
import viewer from "../../viewer/node.cjs";
import { Shot, busiestGates, mark, orbit, writeShot } from "../director.mjs";

const [bundle, activity, output] = process.argv.slice(2);
if (!output) throw Error("Usage: node gate-to-chip.mjs viewer.zip activity.json shot.json");
const { def, libraries } = viewer.readBundle(bundle);
const layout = viewer.parseLayout(def, libraries, true);
const bake = JSON.parse(await readFile(activity, "utf8"));
const [busiest] = busiestGates(layout, bake, 1);
if (!busiest) throw Error("No switching standard cell in this bake");
const [x0, y0, x1, y1] = layout.die;
const span = Math.max(x1 - x0, y1 - y0);

// strip is the delayering height in real µm: 12 is above every layer,
// 0.36 leaves only the gates, diffusion and contacts under metal1.
const ABOVE_METAL = 12,
  GATES = 0.36;
const gate = mark(busiest.anchor, {
  distance: 6,
  azimuth: -25,
  elevation: 38,
  fov: 34,
  spacing: 4,
  strip: ABOVE_METAL,
});
const exposed = mark(busiest.anchor, {
  distance: 8,
  azimuth: 5,
  elevation: 62,
  fov: 36,
  spacing: 2,
  strip: GATES,
});
// Re-deposited by the time the camera clears the neighbourhood.
const block = mark(busiest.anchor, {
  distance: span * 0.12,
  azimuth: 10,
  elevation: 48,
  spacing: 2.5,
  strip: ABOVE_METAL,
});
const core = mark("die", {
  distance: span * 0.55,
  azimuth: 20,
  elevation: 60,
  spacing: 1.5,
  strip: 1e3,
});
const chip = mark("die", { distance: span * 2.1, azimuth: 0, elevation: 78, spacing: 1 });

const shot = new Shot({
  title: "Gate to chip",
  time: [
    [0, 0],
    [18, bake.to - bake.from],
  ],
  trace: { from: bake.from, to: bake.to },
})
  .open({ ...gate, fade: 0, bloom: 1 })
  .hold(0.8, { fade: 1 })
  .move(exposed, 3.2) // etch layer by layer while tipping over the gate
  .hold(1.6) // the flip-flop's transistors, switching
  .fly([block, core, chip], 10) // re-deposit and pull out to the chip, no stops
  .hold(2.4)
  .cue(1.4, { strip: ABOVE_METAL }) // etching starts once the drift is under way
  .caption("Etching away the metal above one flip-flop", 1.2, 4.0)
  .caption(
    `${busiest.master}, switching ${busiest.toggles} times in gate-level simulation`,
    4.2,
    6.8,
  )
  .caption(`${layout.name} · every wire from the routed layout`, 14.6, 18);
console.log(`${busiest.anchor} (${busiest.master}) → ${await writeShot(output, shot)}`);
