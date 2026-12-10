// "This is my base RD32I chip": the finished die turns into its five pipeline
// stages, each stage is called out in turn, then the stack runs the trace.
//
//   node tools/film/scripts/rd32i-intro.mjs viewer.zip activity.json shot.json [timing.json]
//
// The voice-over is never drawn. Its lines only set the pacing: every move
// and callout below is placed relative to them, so once the read is recorded,
// put each line's start and end (seconds) in timing.json and rerun.
import { readFile } from "node:fs/promises";
import viewer from "../../viewer/node.cjs";
import { Shot, mark, writeShot } from "../director.mjs";
import { readTiming, voiceOver } from "../story.mjs";

const [bundle, activity, output, timingFile] = process.argv.slice(2);
if (!output) throw Error("Usage: node rd32i-intro.mjs viewer.zip activity.json shot.json [timing.json]");
const { def, libraries } = viewer.readBundle(bundle);
const layout = viewer.parseLayout(def, libraries, true);
const bake = JSON.parse(await readFile(activity, "utf8"));
const [x0, y0, x1, y1] = layout.die;
const span = Math.max(x1 - x0, y1 - y0);

// The five classic stages and the subsystems each one lights
// (SUBSYSTEMS.stages in tools/viewer/subsystems.js).
const STAGES = [
  { tag: "IF", text: "Instruction fetch", groups: ["fetch"] },
  { tag: "ID", text: "Instruction decode", groups: ["decode"] },
  { tag: "EX", text: "Execute", groups: ["execute", "alu"] },
  { tag: "MEM", text: "Memory access", groups: ["lsu", "csr"] },
  { tag: "WB", text: "Write-back", groups: ["writeback", "regfile"] }
];
// Exploded, each subsystem rides one layer (die span × 0.035 × explode) above
// the last (tools/viewer/signal-modes.js). Aim at the middle of the stages.
const EXPLODE = 0.75;
const groups = viewer.subsystemGroups(layout, viewer.netlistGraph(layout), viewer.SUBSYSTEMS);
const present = [...new Set(groups.order.filter((_, i) => groups.counts[i]))].sort((a, b) => a - b);
const layerOf = id => present.indexOf(groups.order[groups.ids.indexOf(id)]);
const stageLayers = STAGES.flatMap(s => s.groups).map(layerOf).filter(l => l >= 0);
const stepHeight = span * 0.035 * EXPLODE;
// Aim between the die and the top stage so the whole tower stays in frame.
const middle = Math.max(...stageLayers) * stepHeight * 0.5;
const tower = (present.length - 1) * stepHeight;
// Frame the core where most stage cells are: the 5th–95th percentile of
// their centres, so a few cells out by the pads don't widen the shot.
const stageIndex = new Set(STAGES.flatMap(s => s.groups).map(id => groups.ids.indexOf(id)));
const xs = [], ys = [];
layout.cells.forEach(([, , x, y, w, h], cell) => {
  if (stageIndex.has(groups.cells[cell])) { xs.push(x + w / 2); ys.push(y + h / 2); }
});
const pct = (list, q) => list.sort((a, b) => a - b)[Math.floor(q * (list.length - 1))];
const core = [pct(xs, 0.05), pct(ys, 0.05), pct(xs, 0.95), pct(ys, 0.95)];
const coreSpan = Math.max(core[2] - core[0], core[3] - core[1]);
const coreAt = [(core[0] + core[2]) / 2, (core[1] + core[3]) / 2, middle];

// ---- Pacing --------------------------------------------------------------
const STEP = 1.4, SHOW = 1.55;          // a callout every 1.4 s, each up for 1.55 s
const vo = voiceOver({ timing: await readTiming(timingFile) });
vo.line("chip", "This is my base RD32I chip.", 1.2);
vo.line("arch", "It is a five-stage, RISC-V inspired architecture.", vo.end("chip") + 1.6);
// The stages are called out once "five-stage" has been said.
const calloutsAt = Math.max(vo.start("arch") + 1.4, vo.start("arch") + 0.2 + 3.0);
const calloutsEnd = calloutsAt + STEP * (STAGES.length - 1) + SHOW;
vo.line("purpose", "Its sole purpose in life is to be the base architecture so DOOM can design the hardware it wants.",
  calloutsEnd + 0.3);
const end = vo.end("purpose") + 2.6;

// ---- Framings ------------------------------------------------------------
const plan = mark("die", { distance: span * 1.75, azimuth: 0, elevation: 89, fov: 34, spacing: 1, explode: 0 });
const birdsEye = mark("die", { distance: span * 1.45, azimuth: 30, elevation: 50, fov: 34, spacing: 1, explode: 0,
  surface: 1 });
const stages = mark(coreAt, { distance: Math.max(coreSpan, tower) * 2.4, azimuth: 40, elevation: 26, fov: 36, spacing: 1, explode: EXPLODE,
  surface: 0.32 });
const reading = { ...stages, azimuth: 58, elevation: 23 };
// The stack runs while the camera keeps circling it, a little closer.
const running = { ...stages, azimuth: 96, elevation: 20, distance: stages.distance * 0.85 };

const liveAt = calloutsEnd - 0.2;
const shot = new Shot({ title: "RD32I: the base chip", style: "tbt",
  trace: { from: bake.from, to: bake.to },
  // Slow before the stack runs, then two clocks a second (a clock is two ticks).
  time: [[0, 0], [liveAt, 12], [end, Math.min(bake.to - bake.from, 12 + Math.round(4 * (end - liveAt)))]] })
  .open({ ...plan, mode: "die", fade: 0, bloom: 1, live: 0 })
  .hold(0.8, { fade: 1 })
  // "This is my base RD32I chip": orbit down from the plan view.
  .move(birdsEye, vo.end("chip") + 0.4 - 0.8)
  .cue(vo.end("chip") - 0.6, { mode: "subsystems", dissolve: 1.8 })
  // "It is a five-stage ...": the subsystems rise into the exploded stack.
  .move(stages, vo.start("arch") + 3.2 - (vo.end("chip") + 0.4))
  // Callouts, one stage at a time, on a gentle orbit.
  .move(reading, calloutsEnd - (vo.start("arch") + 3.2))
  // "Its sole purpose ...": the stack runs the recorded trace.
  .move({ ...running }, end - 1.2 - calloutsEnd)
  .hold(1.2, { fade: 0 })
  .cue(liveAt, { live: 0 })
  .cue(liveAt + 1.4, { live: 1 });
STAGES.forEach((stage, i) => {
  const from = calloutsAt + STEP * i;
  shot.callout(stage.text, stage.groups, from, from + SHOW, { tag: stage.tag });
});
shot.voice(vo);
console.log(await writeShot(output, shot));
for (const l of vo.list()) console.log(`  ${l.id.padEnd(8)} ${l.start.toFixed(2)}–${l.end.toFixed(2)} s${l.measured ? "" : " (estimated)"}  ${l.text}`);
console.log(`  callouts ${calloutsAt.toFixed(2)}–${calloutsEnd.toFixed(2)} s · live from ${liveAt.toFixed(2)} s · ends ${end.toFixed(2)} s`);
