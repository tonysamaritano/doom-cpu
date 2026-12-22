// "Coming up": five chip designs in a row, with the later chips' stats
// pixelated. Two selected chips lift into a side-by-side comparison that
// rises into subsystems and calls out what changed.
//
//   node tools/film/scripts/coming-up.mjs shot.json [--targets build/targets]
//        [id=viewer.zip ...] [stand-in.zip] [--compare a,b] [--preview]
//
// --targets reads each chip's routed bundle from <dir>/<target>/<target>-viewer.zip.
// id=viewer.zip gives one chip a bundle of its own. A chip with neither draws
// the stand-in bundle at its simulated die size. --compare picks the pair
// that lifts out (default rd32i,rd32im). --preview writes a 960×540 shot.
import { existsSync } from "node:fs";
import { join } from "node:path";
import viewer from "../../viewer/node.cjs";
import { Lineup, writeShot } from "../director.mjs";

const usage =
  "Usage: node coming-up.mjs shot.json [--targets dir] [id=viewer.zip ...] [stand-in.zip] [--compare a,b] [--preview]";
const args = process.argv.slice(2),
  preview = args.includes("--preview");
const option = (name) => {
  const at = args.indexOf(name);
  return at < 0 ? null : (args[at + 1] ?? "");
};
const pair = (option("--compare") ?? "rd32i,rd32im").split(",");
const targets = option("--targets");
const optionValues = new Set(
  ["--compare", "--targets"].flatMap((n) =>
    args.indexOf(n) < 0 ? [] : [args.indexOf(n), args.indexOf(n) + 1],
  ),
);
const positional = args.filter((a, i) => a !== "--preview" && !optionValues.has(i));
const [output, ...rest] = positional;
const standIn = rest.find((a) => !a.includes("="));
const own = new Map(
  rest
    .filter((a) => a.includes("="))
    .map((a) => {
      const at = a.indexOf("=");
      if (at < 1) throw Error(usage);
      return [a.slice(0, at), a.slice(at + 1)];
    }),
);
if (!output || pair.length !== 2) throw Error(usage);

// Each chip's routed target, and the die size (µm) it is drawn at on the
// stand-in until it is routed. Every frame rate but RD32I's example 3.9 is a
// placeholder until the designs are benchmarked. Later chips' stats and frame
// rates stay pixelated in the lineup.
const CHIPS = [
  { id: "rd32i", name: "RD32I", target: "rd32i-rev1-chip-nangate45", die: [800, 800], fps: 3.9 },
  {
    id: "rd32im",
    name: "RD32IM",
    target: "rd32im-unoptimized-chip-nangate45",
    die: [800, 800],
    fps: 9.9,
    redact: ["stats", "fps"],
  },
  {
    id: "rd32imd",
    name: "RD32IMD",
    target: "rd32imd-unoptimized-chip-nangate45",
    die: [800, 800],
    fps: 9.9,
    redact: ["stats", "fps"],
  },
  {
    id: "rd32imd-opt",
    name: "RD32IMD OPT",
    target: "rd32imd-optimized-chip-nangate45",
    die: [800, 800],
    fps: 9.9,
    redact: ["stats", "fps"],
  },
  {
    id: "rd32imd-tp1",
    name: "RD32IMD-TP1",
    target: "rd32imd-tp1-chip-nangate45",
    die: [2600, 2600],
    fps: 9.9,
    redact: ["name", "stats", "fps"],
  },
];
for (const id of [...own.keys(), ...pair])
  if (!CHIPS.some((c) => c.id === id)) throw Error("Unknown chip " + id);
const routedBundle = (chip) => {
  if (own.has(chip.id)) return own.get(chip.id);
  const file = targets && join(targets, chip.target, chip.target + "-viewer.zip");
  return file && existsSync(file) ? file : null;
};
for (const chip of CHIPS) {
  chip.bundle = routedBundle(chip);
  if (!chip.bundle && !standIn) throw Error("No bundle for " + chip.id + " and no stand-in");
}
const files = CHIPS.map((c) => c.bundle ?? standIn);
const bundles = [...new Set(files)];
const [from, to] = pair;
const indexOf = (id) => CHIPS.findIndex((c) => c.id === id);

// The improved subsystem is measured. Stand-in chips are identical, so the
// preview falls back to Fetch to show the callout.
const stats = (file) => {
  const { def, libraries } = viewer.readBundle(file);
  return viewer.chipStats(viewer.parseLayout(def, libraries, true));
};
const improved = viewer.improvedSubsystem(
  viewer.subsystemDeltas(stats(files[indexOf(from)]), stats(files[indexOf(to)])),
);
const highlight = improved ? [improved.id] : ["fetch"];
if (!improved) console.log("Stand-in chips are identical: highlighting fetch for the preview.");

const lineup = new Lineup({ title: "Coming up", preview, bundles, layout: "row" });
CHIPS.forEach((chip, i) => {
  const { die, target, bundle, ...fields } = chip;
  lineup.chip(chip.id, {
    ...fields,
    ...(bundle ? {} : { die }),
    bundle: bundles.indexOf(files[i]),
  });
});
lineup.compare([from, to], { highlight });

// A shallow synchronized camera turn keeps all five packages visible as
// the selected pair rises above the row and moves into the comparison.
const PICK = 6,
  LIFT = 6.5,
  LANDED = 8,
  RISEN = 9.4,
  END = 13;
lineup
  .ring(0, { rowScale: 0.94, rowY: 0.7, compare: 0, callout: 0, fade: 0 })
  .ring(0.6, { fade: 1 })
  .ring(PICK, { rowScale: 0.99, rowY: 0.71 })
  .ring(LIFT, {})
  .ring(LANDED, { compare: 1 })
  .ring(RISEN + 0.2, { callout: 0 })
  .ring(RISEN + 1.2, { callout: 1 })
  .ring(END - 0.6, { fade: 1 })
  .ring(END, { fade: 0 });

for (const { id, redact = [] } of CHIPS) {
  const redactions = Object.fromEntries(
    ["Name", "Stats"].filter((f) => redact.includes(f.toLowerCase())).map((f) => ["redact" + f, 1]),
  );
  lineup
    .view(id, 0, {
      mode: "die",
      elevation: 70,
      azimuth: -8,
      distance: 2.25,
      select: 0,
      opacity: 1,
      ...redactions,
    })
    .view(id, PICK, { elevation: 74, azimuth: 10 });
  if (id !== from && id !== to) {
    lineup.view(id, LIFT, { opacity: 0.55 }).view(id, LIFT + 0.4, { opacity: 0 });
    continue;
  }
  lineup
    .view(id, LIFT, { select: 1 })
    .view(id, LANDED, {
      mode: "subsystems",
      dissolve: 1,
      ...Object.fromEntries(Object.keys(redactions).map((key) => [key, 0])),
    })
    .view(id, RISEN, { elevation: 55, azimuth: 24, distance: 1.75, explode: 0.75 });
  if (id === to) lineup.view(id, RISEN + 0.8, { emphasis: 1 });
}

console.log(await writeShot(output, lineup));
