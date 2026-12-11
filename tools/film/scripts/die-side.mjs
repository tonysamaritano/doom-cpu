// The die in Die mode beside a title: it holds on the right third, dives to
// the busiest gate's transistors (dissolving into the etchable stack view at
// cell depth), and pulls back out to the left third.
//
//   node tools/film/scripts/die-side.mjs viewer.zip activity.json shot.json [--preview]
//
// screen places the die across the frame (-1 left edge, 1 right edge) and
// depth() picks any stop from the whole die (0) to the transistors (1), so the
// same calls frame a thumbnail, a title card or a dive. --preview writes a
// 960×540 shot.
//
// The video's die is RD32IMD (optimized): its bundle is
// build/targets/rd32imd-optimized-chip-nangate45/rd32imd-optimized-chip-nangate45-viewer.zip
// and its activity is the chip capture baked over ticks 0–79 into
// build/targets/rd32imd-optimized-chip-activity/activity.json.
import { readFile } from "node:fs/promises";
import viewer from "../../viewer/node.cjs";
import { Shot, busiestGates, depth, writeShot } from "../director.mjs";

const args = process.argv.slice(2), preview = args.includes("--preview");
const [bundle, activity, output] = args.filter(a => a !== "--preview");
if (!output) throw Error("Usage: node die-side.mjs viewer.zip activity.json shot.json [--preview]");
const { def, libraries } = viewer.readBundle(bundle);
const layout = viewer.parseLayout(def, libraries, true);
const bake = JSON.parse(await readFile(activity, "utf8"));
const [busiest] = busiestGates(layout, bake, 1);
if (!busiest) throw Error("No switching standard cell in this bake");

// The thumbnail's view: the die face tipped toward the camera, one third in
// from either side.
const RIGHT = 0.38, LEFT = -0.38;
const at = (level, framing) => depth(layout, busiest.anchor, level, framing);
const right = at("die", { azimuth: -32, elevation: 62, screen: RIGHT });
const left = at("die", { azimuth: 32, elevation: 62, screen: LEFT });
const block = at("block", { azimuth: -8, elevation: 60, screen: 0.15 });
const cell = at("cell", { azimuth: 0, elevation: 50, screen: 0 });
const transistor = at("transistor", { azimuth: 5, elevation: 62, screen: 0 });

const END = 13;
const shot = new Shot({ title: "Die beside a title", trace: { from: bake.from, to: bake.to },
  ...(preview ? { width: 960, height: 540 } : {}), time: [[0, 0], [END, bake.to - bake.from]] })
  .open({ ...right, fade: 0 })
  .hold(0.6, { fade: 1 })
  .hold(1.2)
  .fly([block, cell, transistor], 4.2)      // dive: the lens recentres as the die fills the frame
  .hold(1.2)
  .fly([block, left], 4.0)                  // back out to the other side
  .hold(1.2)
  .hold(0.6, { fade: 0 });
console.log(`${busiest.anchor} (${busiest.master}) → ${await writeShot(output, shot)}`);
