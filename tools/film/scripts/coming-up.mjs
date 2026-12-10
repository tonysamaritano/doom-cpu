// "Coming up": the five chip designs on a turntable, the later ones' stats
// pixelated, then RD32I and RD32IM lift out of the ring into a comparison
// that rises into subsystems and calls out what changed.
//
//   node tools/film/scripts/coming-up.mjs shot.json stand-in.zip [id=viewer.zip ...]
//        [--compare a,b] [--preview]
//
// The stand-in bundle is drawn for every chip whose design is not routed yet,
// at that chip's simulated die size. id=viewer.zip gives a routed chip its own
// bundle, drawn at its measured die size. --compare picks the pair that lifts
// out (default rd32i,rd32im). --preview writes a 960×540 shot.
import viewer from "../../viewer/node.cjs";
import { Lineup, writeShot } from "../director.mjs";

const usage = "Usage: node coming-up.mjs shot.json stand-in.zip [id=viewer.zip ...] [--compare a,b] [--preview]";
const args = process.argv.slice(2), preview = args.includes("--preview");
const pairAt = args.indexOf("--compare");
const pair = pairAt < 0 ? ["rd32i", "rd32im"] : (args[pairAt + 1] ?? "").split(",");
const positional = args.filter((a, i) => a !== "--preview" && i !== pairAt && i !== pairAt + 1);
const [output, standIn, ...routed] = positional;
if (!standIn || pair.length !== 2) throw Error(usage);
const own = new Map(routed.map(a => {
  const at = a.indexOf("=");
  if (at < 1) throw Error(usage);
  return [a.slice(0, at), a.slice(at + 1)];
}));

// Die sizes (µm) simulate each design on the stand-in layout until it is
// routed; a routed chip's own bundle replaces both. RD32I is about 800 µm and
// RD32IMD-TP0 about 2.6 mm; the rest, and every frame rate but RD32I's
// example 3.9, are placeholders until those designs are benchmarked. Later
// chips' stats and frame rates stay pixelated in the ring.
const CHIPS = [
  { id: "rd32i", name: "RD32I", die: [800, 800], fps: 3.9 },
  { id: "rd32im", name: "RD32IM", die: [1000, 1000], fps: 9.9, redact: ["stats", "fps"] },
  { id: "rd32imd", name: "RD32IMD", die: [1300, 1300], fps: 9.9, redact: ["stats", "fps"] },
  { id: "rd32imd-tp0", name: "RD32IMD-TP0", die: [2600, 2600], fps: 9.9, redact: ["stats", "fps"] },
  { id: "rd32imd-tp1", name: "RD32IMD-TP1", die: [2800, 2800], fps: 9.9, redact: ["name", "stats", "fps"] }
];
for (const id of [...own.keys(), ...pair])
  if (!CHIPS.some(c => c.id === id)) throw Error("Unknown chip " + id);
const files = CHIPS.map(c => own.get(c.id) ?? standIn);
const bundles = [...new Set(files)];
const [from, to] = pair;
const indexOf = id => CHIPS.findIndex(c => c.id === id);

// The improved subsystem is measured. Stand-in chips are identical, so the
// preview falls back to Fetch to show the callout.
const stats = file => {
  const { def, libraries } = viewer.readBundle(file);
  return viewer.chipStats(viewer.parseLayout(def, libraries, true));
};
const improved = viewer.improvedSubsystem(viewer.subsystemDeltas(stats(files[indexOf(from)]), stats(files[indexOf(to)])));
const highlight = improved ? [improved.id] : ["fetch"];
if (!improved) console.log("Stand-in chips are identical: highlighting fetch for the preview.");

const lineup = new Lineup({ title: "Coming up", preview, bundles });
CHIPS.forEach((chip, i) => {
  const { die, ...rest } = chip;
  lineup.chip(chip.id, { ...rest, ...(own.has(chip.id) ? {} : { die }), bundle: bundles.indexOf(files[i]) });
});
lineup.compare([from, to], { highlight });

// The turntable: a slow turn that lands the pair either side of the front
// (chip i sits at spin + 72i degrees; 0 faces the camera).
const step = 360 / CHIPS.length;
const gap = ((indexOf(to) - indexOf(from)) * step % 360 + 540) % 360 - 180;   // shortest arc
const landing = -(indexOf(from) * step + gap / 2);
const PICK = 6.0, LIFT = 6.5, LANDED = 8.0, RISEN = 9.4, END = 13;
lineup.ring(0, { spin: landing + 144, compare: 0, callout: 0, fade: 0 })
  .ring(0.6, { fade: 1 })
  .ring(PICK, { spin: landing })
  .ring(LIFT, {})
  .ring(LANDED, { compare: 1 })
  .ring(RISEN + 0.2, { callout: 0 })
  .ring(RISEN + 1.2, { callout: 1 })
  .ring(END - 0.6, { fade: 1 })
  .ring(END, { fade: 0 });
// Selection, then both chips rise into their subsystems as they land. A
// compared chip's name and stats unpixelate as it lands; its frame rate
// stays hidden.
for (const id of [from, to]) {
  const redact = CHIPS[indexOf(id)].redact ?? [];
  const hidden = ["name", "stats"].filter(f => redact.includes(f));
  const key = f => "redact" + f[0].toUpperCase() + f.slice(1);
  const at = v => Object.fromEntries(hidden.map(f => [key(f), v]));
  lineup.view(id, 0, { select: 0, elevation: 90, azimuth: 0, distance: 1.75, explode: 0, emphasis: 0, ...at(1) })
    .view(id, PICK, {})
    .view(id, LIFT, { select: 1 })
    .view(id, LANDED, { mode: "subsystems", dissolve: 1.0, ...at(0) })
    .view(id, RISEN, { elevation: 55, azimuth: 24, distance: 1.75, explode: 0.75 });
  if (id === to) lineup.view(id, RISEN + 0.8, { emphasis: 1 });
}

console.log(await writeShot(output, lineup));
