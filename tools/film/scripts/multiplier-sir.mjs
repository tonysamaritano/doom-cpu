// "DOOM shaped five versions of this chip ... A multiplier, sir.": the five
// routed dies sit side by side, then RD32I moves into an angled close-up
// on the left (the right stays clear for the Doomguy overlay), its 3.9 FPS
// baseline comes and goes, then the camera pulls back as RD32IM slides in from
// the right, both rise into their subsystems, the multiply/divide unit is
// called out, and 3.9 and 9.4 FPS land together.
//
//   node tools/film/scripts/multiplier-sir.mjs shot.json [--targets build/targets]
//        [--timing multiplier-sir.timing.json] [--draft]
//
// Every move hangs off the cues in the timing file (seconds from the cut out
// of the BFG flash). After recording, put the measured word times there and
// rerender: holds keep their length and moves stretch between cues.
// The default render is 3840×2160 at 60 fps; --draft is 1280×720 at 30 fps.
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { Lineup, writeShot } from "../director.mjs";

const args = process.argv.slice(2);
const option = (name, fallback) => {
  const at = args.indexOf(name);
  return at < 0 ? fallback : args[at + 1];
};
const output = args.find(
  (a, i) => !a.startsWith("--") && !["--targets", "--timing"].includes(args[i - 1]),
);
if (!output)
  throw Error("Usage: node multiplier-sir.mjs shot.json [--targets dir] [--timing file] [--draft]");
const targets = option("--targets", "build/targets");
const timingFile = option(
  "--timing",
  fileURLToPath(new URL("multiplier-sir.timing.json", import.meta.url)),
);
const T = JSON.parse(await readFile(timingFile, "utf8"));
const CUES = [
  "select",
  "isolated",
  "baseFpsIn",
  "baseFpsOut",
  "doomguy",
  "sir",
  "entered",
  "settled",
  "fpsReveal",
  "solo",
  "end",
];
CUES.forEach((cue, i) => {
  if (!Number.isFinite(T[cue])) throw Error(timingFile + " needs a time for " + cue);
  if (i && T[cue] < T[CUES[i - 1]]) throw Error(cue + " comes before " + CUES[i - 1]);
});

const NOTE = "PROJECTED FPS · SIM @ 50 MHZ";
const CHIPS = [
  { id: "rd32i", name: "RD32I", target: "rd32i-rev1-chip-nangate45", fps: 3.9, note: NOTE },
  {
    id: "rd32im",
    name: "RD32IM",
    target: "rd32im-unoptimized-chip-nangate45",
    fps: 9.4,
    note: NOTE,
    redact: ["name", "stats", "fps"],
  },
  {
    id: "rd32imd",
    name: "RD32IMD",
    target: "rd32imd-unoptimized-chip-nangate45",
    redact: ["name", "stats"],
  },
  {
    id: "rd32imd-opt",
    name: "RD32IMD OPT",
    target: "rd32imd-optimized-chip-nangate45",
    redact: ["name", "stats"],
  },
  {
    id: "rd32imd-tp1",
    name: "RD32IMD-TP1",
    target: "rd32imd-tp1-chip-nangate45",
    redact: ["name", "stats"],
  },
];
const bundles = CHIPS.map((c) => join(targets, c.target, c.target + "-viewer.zip"));
const size = args.includes("--draft")
  ? { width: 1280, height: 720, fps: 30 }
  : { width: 3840, height: 2160, fps: 60 };
const shot = new Lineup({ title: "A multiplier, sir", bundles, size, layout: "row" });
CHIPS.forEach(({ target, ...chip }, i) => shot.chip(chip.id, { ...chip, bundle: i }));
shot.compare(["rd32i", "rd32im"], { highlight: ["muldiv"] });

// Track the whole row until "first." RD32I lifts in place before moving
// to the close-up, while the rest of the row goes dark.
const OPEN = { elevation: 70, azimuth: -8, distance: 2.25 };
const PICK = { elevation: 74, azimuth: 10 };
const pop = Math.min(0.38, (T.isolated - T.select) * 0.38);
shot
  .ring(0, { rowScale: 0.94, rowY: 0.7, compare: 0, callout: 0, fade: 1 })
  .ring(T.select, { rowScale: 0.99, rowY: 0.71 })
  .ring(T.select + pop, { compare: 0 })
  .ring(T.isolated, { compare: 1 })
  .ring(T.entered + Math.min(0.15, T.settled - T.entered), { callout: 0 })
  .ring(Math.min(T.settled + 0.25, T.end), { callout: 1 })
  .ring(T.end, {});

// The comparison: both dies side by side at one scale, risen into their
// subsystems with everything but multiply/divide stepped back on both, so the
// one new block reads, and both rates land. On `solo` RD32I slides out left,
// RD32IM takes the centre and the camera flies into its subsystem tower,
// lowering and turning so the layers separate, through the question.
const CLOSE = { stageX: 0.31, stageY: 0.43, stageSize: 0.66, elevation: 58, azimuth: -20 };
const PAIR = {
  stageSize: 0.52,
  stageY: 0.42,
  elevation: 55,
  azimuth: 24,
  explode: 0.75,
  emphasis: 0.6,
  focus: 0,
};
const FLY = {
  stageX: 0.5,
  stageY: 0.52,
  stageSize: 0.7,
  focus: 1,
  aim: 1,
  elevation: 40,
  azimuth: 52,
  explode: 1,
  emphasis: 0.8,
  card: 0,
};
const X = { rd32i: 0.265, rd32im: 0.735 };
const leave = Math.min(0.7, T.end - T.solo);
function comparison(id) {
  shot
    .view(id, T.entered, {
      stageX: X[id],
      stageSize: PAIR.stageSize,
      stageY: PAIR.stageY,
      focus: PAIR.focus,
      aim: 0,
      card: 1,
      opacity: 1,
      mode: "subsystems",
      dissolve: Math.min(0.6, T.settled - T.entered),
    })
    .view(id, T.settled, {
      elevation: PAIR.elevation,
      azimuth: PAIR.azimuth,
      explode: PAIR.explode,
      emphasis: PAIR.emphasis,
    })
    .view(id, T.fpsReveal, {})
    .view(id, Math.min(T.fpsReveal + 0.35, T.solo), { rate: 1 })
    .view(id, T.solo, {});
}

// RD32I: forward, then an angled close-up on the left that drifts slowly
// through the hold, then the pullback to the comparison's left place.
shot
  .view("rd32i", 0, {
    mode: "die",
    stage: 0,
    select: 0,
    ...OPEN,
    explode: 0,
    emphasis: 0,
    rate: 0,
    stageX: CLOSE.stageX,
    stageY: CLOSE.stageY,
    stageSize: CLOSE.stageSize,
  })
  .view("rd32i", T.select, PICK)
  .view("rd32i", T.select + pop, { select: 1, stage: 0 })
  .view("rd32i", T.isolated, { stage: 1, elevation: CLOSE.elevation, azimuth: CLOSE.azimuth })
  .view("rd32i", T.baseFpsIn, {})
  .view("rd32i", Math.min(T.baseFpsIn + 0.35, T.baseFpsOut), { rate: 1 })
  .view("rd32i", T.baseFpsOut, {})
  .view("rd32i", Math.min(T.baseFpsOut + 0.35, T.sir), { rate: 0 })
  .view("rd32i", T.sir, { azimuth: CLOSE.azimuth + 6 });
comparison("rd32i");
shot.view("rd32i", T.solo + leave, { stageX: -0.3, opacity: 0 }).view("rd32i", T.end, {});

// RD32IM: fades out of the lineup to a waiting place off the right edge, then
// slides in on "sir" at RD32I's scale.
const OFF = 1.45;
shot
  .view("rd32im", 0, {
    mode: "die",
    stage: 0,
    opacity: 1,
    rate: 0,
    redactName: 1,
    redactStats: 1,
    redactFps: 1,
    ...OPEN,
    explode: 0,
    emphasis: 0,
    stageX: OFF,
    stageY: PAIR.stageY,
    stageSize: PAIR.stageSize,
  })
  .view("rd32im", T.select, PICK)
  .view("rd32im", T.select + pop, { opacity: 0 })
  .view("rd32im", T.isolated, { stage: 1, elevation: CLOSE.elevation, azimuth: CLOSE.azimuth + 6 })
  .view("rd32im", Math.min(T.isolated + 0.05, T.sir), { opacity: 1 })
  .view("rd32im", T.sir, { redactName: 0, redactStats: 0, redactFps: 0 });
comparison("rd32im");
// The fly-in starts as RD32I leaves and lands a beat before the cut, then
// drifts so the picture never freezes.
const landed = Math.max(T.solo + leave, T.end - 1);
shot
  .view("rd32im", T.solo + leave, { card: 0, stageX: 0.5 })
  .view("rd32im", landed, FLY)
  .view("rd32im", T.end, { azimuth: FLY.azimuth + 6, elevation: FLY.elevation - 2 });

for (const { id } of CHIPS.slice(2)) shot.view(id, 0, OPEN).view(id, T.select, PICK);

console.log(await writeShot(output, shot));
