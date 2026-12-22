// From the thumbnail to the transistors: the first frame is the thumbnail's
// exact framing (die-side.mjs at THUMBNAIL_AT), then one 2.6 s flight dives
// into the busiest gate, dissolving into the etchable stack and stripping
// the metal off its transistors. No words.
//
//   node tools/film/scripts/thumbnail-dive.mjs viewer.zip activity.json shot.json [--preview]
//
// The video die is RD32IMD (optimized); see die-side.mjs for its inputs.
// Full size is 3840×2160 at 60 fps; --preview writes 960×540 at 30 fps.
import { readFile } from "node:fs/promises";
import viewer from "../../viewer/node.cjs";
import { Shot, busiestGates, writeShot } from "../director.mjs";
import { DIE_SIDE_SECONDS, THUMBNAIL_AT, thumbnailMarks } from "./thumbnail-framing.mjs";

const args = process.argv.slice(2),
  preview = args.includes("--preview");
const [bundle, activity, output] = args.filter((a) => a !== "--preview");
if (!output)
  throw Error("Usage: node thumbnail-dive.mjs viewer.zip activity.json shot.json [--preview]");
const { def, libraries } = viewer.readBundle(bundle);
const layout = viewer.parseLayout(def, libraries, true);
const bake = JSON.parse(await readFile(activity, "utf8"));
const [busiest] = busiestGates(layout, bake, 1);
if (!busiest) throw Error("No switching standard cell in this bake");
const { right, block, cell, transistor } = thumbnailMarks(layout, busiest.anchor);

// The trace runs at die-side's rate from the thumbnail's moment.
const DIVE = 2.6,
  length = bake.to - bake.from,
  rate = length / DIE_SIDE_SECONDS;
const shot = new Shot({
  title: "Thumbnail to transistors",
  trace: { from: bake.from, to: bake.to },
  ...(preview ? { width: 960, height: 540, fps: 30 } : { width: 3840, height: 2160, fps: 60 }),
  time: [
    [0, THUMBNAIL_AT * rate],
    [DIVE, Math.min(length, (THUMBNAIL_AT + DIVE) * rate)],
  ],
})
  .open({ ...right, fade: 1 })
  // A short dissolve: the stack takes over at cell depth, before the etch.
  .fly([block, { ...cell, dissolve: 0.3 }, transistor], DIVE);
console.log(`${busiest.anchor} (${busiest.master}) → ${await writeShot(output, shot)}`);
