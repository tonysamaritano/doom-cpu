// "This is my base RD32I chip": the finished die turns into its five pipeline
// stages, each stage is called out in turn, then the stack runs the trace.
//
//   node tools/film/scripts/rd32i-intro.mjs viewer.zip activity.json shot.json [timing.json] [--preview]
//
// --preview writes a 960×540 shot for quick iteration renders.
//
// The voice-over is never drawn. Its lines only set the pacing: every move
// and callout below is placed relative to them, so once the read is recorded,
// put each line's start and end (seconds) in timing.json and rerun.
import { readFile } from "node:fs/promises";
import viewer from "../../viewer/node.cjs";
import { Shot, mark, writeShot } from "../director.mjs";
import { readTiming, voiceOver } from "../story.mjs";

const args = process.argv.slice(2),
  preview = args.includes("--preview");
const [bundle, activity, output, timingFile] = args.filter((a) => a !== "--preview");
if (!output)
  throw Error(
    "Usage: node rd32i-intro.mjs viewer.zip activity.json shot.json [timing.json] [--preview]",
  );
const { def, libraries } = viewer.readBundle(bundle);
const layout = viewer.parseLayout(def, libraries, true);
const bake = JSON.parse(await readFile(activity, "utf8"));
const [x0, y0, x1, y1] = layout.die;
const span = Math.max(x1 - x0, y1 - y0);

// The five classic stages and the subsystems each one lights
// (SUBSYSTEMS.stages in tools/viewer/subsystems.js).
const STAGES = [
  { tag: "IF", text: "Fetch", groups: ["fetch"] },
  { tag: "ID", text: "Decode", groups: ["decode"] },
  { tag: "EX", text: "Execute", groups: ["execute", "alu"] },
  { tag: "MEM", text: "Memory access", groups: ["lsu", "csr"] },
  { tag: "WB", text: "Write-back", groups: ["writeback", "regfile"] },
];
// Exploded, subsystems ride the layers groups.js defines (subsystemLayers).
const EXPLODE = 0.75;
const groups = viewer.subsystemGroups(layout, viewer.netlistGraph(layout), viewer.SUBSYSTEMS);
const layers = viewer.subsystemLayers(groups);
const stageLayers = STAGES.flatMap((s) => s.groups).map((id) => layers[groups.ids.indexOf(id)]);
const stepHeight = span * viewer.SUBSYSTEM_LAYER * EXPLODE;
// Aim between the die and the top stage so the whole tower stays in frame.
const middle = Math.max(...stageLayers) * stepHeight * 0.5;
const tower = Math.max(...layers) * stepHeight;
// Frame the core where most stage cells are: the 5th–95th percentile of
// their centres, so a few cells out by the pads don't widen the shot.
const stageIndex = new Set(STAGES.flatMap((s) => s.groups).map((id) => groups.ids.indexOf(id)));
const xs = [],
  ys = [];
layout.cells.forEach(([, , x, y, w, h], cell) => {
  if (stageIndex.has(groups.cells[cell])) {
    xs.push(x + w / 2);
    ys.push(y + h / 2);
  }
});
const pct = (list, q) => list.sort((a, b) => a - b)[Math.floor(q * (list.length - 1))];
const core = [pct(xs, 0.05), pct(ys, 0.05), pct(xs, 0.95), pct(ys, 0.95)];
const coreSpan = Math.max(core[2] - core[0], core[3] - core[1]);
const coreAt = [(core[0] + core[2]) / 2, (core[1] + core[3]) / 2, middle];

// ---- Pacing --------------------------------------------------------------
// About nine seconds: the lines run nearly back to back at Tony's pace.
const STEP = 0.5,
  SHOW = 0.65; // a callout every 0.5 s, each up for 0.65 s
const vo = voiceOver({ timing: await readTiming(timingFile), wordsPerSecond: 4.5, tail: 0.1 });
vo.line("chip", "This is my base RD32I chip.", 0.15);
vo.line("arch", "It is a five-stage, RISC-V inspired architecture.", vo.end("chip") + 0.05);
// The stages are called out from "five-stage".
const calloutsAt = vo.start("arch") + 0.6;
const calloutsEnd = calloutsAt + STEP * (STAGES.length - 1) + SHOW;
vo.line(
  "purpose",
  "Its sole purpose in life is to be the base architecture so DOOM can design the hardware it wants.",
  vo.end("arch") + 0.05,
);
const end = vo.end("purpose") + 0.4;

// ---- Framings ------------------------------------------------------------
const plan = mark("die", {
  distance: span * 1.75,
  azimuth: 0,
  elevation: 89,
  fov: 34,
  spacing: 1,
  explode: 0,
});
const birdsEye = mark("die", {
  distance: span * 1.5,
  azimuth: 20,
  elevation: 62,
  fov: 34,
  spacing: 1,
  explode: 0,
});
const stages = mark(coreAt, {
  distance: Math.max(coreSpan, tower) * 2.4,
  azimuth: 36,
  elevation: 32,
  fov: 36,
  spacing: 1,
  explode: EXPLODE,
});
const reading = { ...stages, azimuth: 50, elevation: 28 };
// The stack runs while the camera keeps circling it, a little closer.
const running = { ...stages, azimuth: 84, elevation: 24, distance: stages.distance * 0.85 };

const liveAt = calloutsEnd - 0.2;
const risen = Math.min(calloutsAt + STEP * 2, vo.start("arch") + 1.6);
const shot = new Shot({
  title: "RD32I: the base chip",
  trace: { from: bake.from, to: bake.to },
  ...(preview ? { width: 960, height: 540 } : {}),
  // Slow before the stack runs, then two clocks a second (a clock is two ticks).
  time: [
    [0, 0],
    [liveAt, 12],
    [end, Math.min(bake.to - bake.from, 12 + Math.round(4 * (end - liveAt)))],
  ],
})
  .open({ ...plan, mode: "die", fade: 0, bloom: 1, live: 0 })
  .hold(0.3, { fade: 1 })
  // "This is my base RD32I chip": orbit down from the plan view.
  .move(birdsEye, vo.end("chip") - 0.3)
  .cue(vo.end("chip") - 0.9, { mode: "subsystems", dissolve: 1.0 })
  // "It is a five-stage ...": the subsystems rise and the camera closes in;
  // the stages are called out as they arrive.
  .move(stages, risen - vo.end("chip"))
  .move(reading, calloutsEnd - risen)
  // "Its sole purpose ...": the stack runs the recorded trace.
  .move(running, end - 0.35 - calloutsEnd)
  .hold(0.35, { fade: 0 })
  .cue(liveAt, { live: 0 })
  .cue(liveAt + 0.6, { live: 1 });
// Each stage stays labelled once revealed, highlighted only while it is new.
// Labels alternate sides so the five stack evenly in the margins.
STAGES.forEach((stage, i) => {
  const from = calloutsAt + STEP * i;
  shot.callout(stage.text, stage.groups, from, end, {
    tag: stage.tag,
    focus: SHOW,
    side: i % 2 ? 1 : -1,
    color: "subsystem",
  });
});
shot.voice(vo);
console.log(await writeShot(output, shot));
for (const l of vo.list())
  console.log(
    `  ${l.id.padEnd(8)} ${l.start.toFixed(2)}–${l.end.toFixed(2)} s${l.measured ? "" : " (estimated)"}  ${l.text}`,
  );
console.log(
  `  callouts ${calloutsAt.toFixed(2)}–${calloutsEnd.toFixed(2)} s · live from ${liveAt.toFixed(2)} s · ends ${end.toFixed(2)} s`,
);
