// "Coming up": the five chip designs on a turntable, the later ones' stats
// pixelated, then RD32I and RD32IM lift out of the ring into a comparison
// that rises into subsystems and calls out what changed.
//
//   node tools/film/scripts/coming-up.mjs shot.json viewer.zip [viewer.zip ×4] [--preview]
//
// One bundle stands in for all five chips until their designs are routed.
// Bundles are given in lineup order. --preview writes a 960×540 shot.
import viewer from "../../viewer/node.cjs";
import { Lineup, writeShot } from "../director.mjs";

const args = process.argv.slice(2), preview = args.includes("--preview");
const [output, ...given] = args.filter(a => a !== "--preview");
if (!given.length) throw Error("Usage: node coming-up.mjs shot.json viewer.zip [viewer.zip ×4] [--preview]");

// Die sizes (µm) simulate each design on the stand-in layout: RD32I is about
// 800 µm and RD32IMD-TP0 about 2.6 mm; the rest, and every frame rate but
// RD32I's example 3.9, are placeholders until those designs are routed and
// benchmarked. Their stats and frame rates stay pixelated here.
const CHIPS = [
  { id: "rd32i", name: "RD32I", die: [800, 800], fps: 3.9 },
  { id: "rd32im", name: "RD32IM", die: [1000, 1000], fps: 9.9, redact: ["stats", "fps"] },
  { id: "rd32imd", name: "RD32IMD", die: [1300, 1300], fps: 9.9, redact: ["stats", "fps"] },
  { id: "rd32imd-tp0", name: "RD32IMD-TP0", die: [2600, 2600], fps: 9.9, redact: ["stats", "fps"] },
  { id: "rd32imd-tp1", name: "RD32IMD-TP1", die: [2800, 2800], fps: 9.9, redact: ["name", "stats", "fps"] }
];
const files = CHIPS.map((_, i) => given[Math.min(i, given.length - 1)]);
const bundles = [...new Set(files)];
const [from, to] = ["rd32i", "rd32im"];

// The improved subsystem is measured. Stand-in chips are identical, so the
// preview falls back to Fetch to show the callout.
const stats = file => {
  const { def, libraries } = viewer.readBundle(file);
  return viewer.chipStats(viewer.parseLayout(def, libraries, true));
};
const improved = viewer.improvedSubsystem(viewer.subsystemDeltas(stats(files[0]), stats(files[1])));
const highlight = improved ? [improved.id] : ["fetch"];
if (!improved) console.log("Stand-in chips are identical: highlighting fetch for the preview.");

const lineup = new Lineup({ title: "Coming up", preview, bundles });
CHIPS.forEach((chip, i) => lineup.chip(chip.id, { ...chip, bundle: bundles.indexOf(files[i]) }));
lineup.compare([from, to], { highlight });

// The turntable: a slow turn that lands RD32I and RD32IM either side of
// the front (chip i sits at spin + 72i degrees; 0 faces the camera).
const PICK = 6.0, LIFT = 6.5, LANDED = 8.0, RISEN = 9.4, END = 13;
lineup.ring(0, { spin: 108, compare: 0, callout: 0, fade: 0 })
  .ring(0.6, { fade: 1 })
  .ring(PICK, { spin: -36 })
  .ring(LIFT, {})
  .ring(LANDED, { compare: 1 })
  .ring(RISEN + 0.2, { callout: 0 })
  .ring(RISEN + 1.2, { callout: 1 })
  .ring(END - 0.6, { fade: 1 })
  .ring(END, { fade: 0 });
// Selection, then both chips rise into their subsystems as they land. The
// second chip's stats unpixelate as it is compared; its frame rate stays
// hidden.
for (const id of [from, to]) {
  const second = id === to;
  lineup.view(id, 0, { select: 0, elevation: 90, azimuth: 0, distance: 1.75, explode: 0, emphasis: 0,
    ...(second ? { redactStats: 1 } : {}) })
    .view(id, PICK, {})
    .view(id, LIFT, { select: 1 })
    .view(id, LANDED, { mode: "subsystems", dissolve: 1.0, ...(second ? { redactStats: 0 } : {}) })
    .view(id, RISEN, { elevation: 55, azimuth: 24, distance: 1.75, explode: 0.75 });
  if (second) lineup.view(id, RISEN + 0.8, { emphasis: 1 });
}

console.log(await writeShot(output, lineup));
