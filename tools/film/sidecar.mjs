// Export a die film's pipeline evidence for 2D motion graphics drawn elsewhere.
//
//   node sidecar.mjs ACTIVITY.json SHOT.json OUT.json
//
// The output is in shot seconds: each clock edge with the instruction address in
// IF, ID, EX, MEM and WB (-1 when empty), each register retirement, and the
// program ranges and assembly text in absolute VCD ticks. It carries no picture, so
// a strip or callout in another tool stays locked to the rendered plate.
import { randomUUID } from "node:crypto";
import { readFile, rename, rm, writeFile } from "node:fs/promises";
import { basename } from "node:path";
import viewer from "../viewer/node.cjs";

const [activityPath, shotPath, outPath, bundlePath] = process.argv.slice(2);
if (!outPath) throw Error("usage: sidecar.mjs ACTIVITY.json SHOT.json OUT.json [viewer.zip]");
const activity = JSON.parse(await readFile(activityPath, "utf8"));
const shot = JSON.parse(await readFile(shotPath, "utf8"));
const defaults = JSON.parse(await readFile(new URL("defaults.json", import.meta.url), "utf8"));
let layout;
if (bundlePath) {
  if ((await viewer.digest(bundlePath)) !== activity.sources.bundle)
    throw Error("Activity belongs to a different bundle");
  const { def, libraries } = viewer.readBundle(bundlePath);
  layout = viewer.parseLayout(def, libraries, true);
}
const edit = viewer.resolveFilmShot(defaults, shot, activity, layout);
if (!activity.pipeline) throw Error("Bake has no pipeline occupancy");
const keys = edit.time;
if (keys.some(([, tick], i) => i > 0 && tick < keys[i - 1][1]))
  throw Error("Pipeline sidecar requires nondecreasing trace ticks");
const firstTick = viewer.filmTickAt(keys, 0);
const lastTick = viewer.filmTickAt(keys, edit.duration);

// Shot time keys map seconds to ticks; invert the piecewise-linear map.
function seconds(tick) {
  if (tick < firstTick || tick > lastTick) return null;
  if (tick === firstTick) return 0;
  const i = keys.findIndex(([, t]) => t >= tick);
  const [t0, k0] = keys[i - 1];
  const [t1, k1] = keys[i];
  return t0 + ((t1 - t0) * (tick - k0)) / (k1 - k0);
}
const round = (t) => Math.round(t * 1000) / 1000;
const cycles = activity.pipeline
  .map(([edge, ...slots]) => ({ t: seconds(edge), slots, traceTick: activity.from + edge }))
  .filter((c) => c.t !== null)
  .map((c) => ({ ...c, t: round(c.t) }));
const retire = (activity.retirements ?? [])
  .filter((r) => r.write && r.rd)
  .map((r) => ({
    t: seconds(r.at),
    pc: r.pc,
    rd: r.rd,
    value: r.data >>> 0,
    traceTick: activity.from + r.at,
  }))
  .filter((r) => r.t !== null)
  .map((r) => ({ ...r, t: round(r.t) }));
const programs = edit.programs ?? [];
const assembly = new Map();
for (const program of programs)
  for (const [pc, text] of Object.entries(program.asm))
    assembly.set(pc, !assembly.has(pc) || assembly.get(pc) === text ? text : null);
const asm = Object.fromEntries([...assembly].filter(([, text]) => text !== null));

const data = {
  format: "doom-cpu.pipeline-sidecar.v1",
  duration: edit.duration,
  fps: edit.fps,
  stages: activity.pipelineLabels ?? ["Fetch", "Decode", "Execute", "Memory", "Write back"],
  source: {
    activity: basename(activityPath),
    design: activity.design,
    sources: activity.sources,
  },
  cycles,
  retire,
  programs,
  asm,
};
const temp = outPath + "." + randomUUID() + ".tmp";
try {
  await writeFile(temp, JSON.stringify(data, null, 1) + "\n");
  await rename(temp, outPath);
} finally {
  await rm(temp, { force: true });
}
console.log(`${cycles.length} edges, ${retire.length} retirements in ${edit.duration} s`);
