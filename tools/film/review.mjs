// Review a die-film shot before rendering it.
//
//   node tools/film/review.mjs viewer.zip shot.json
//       Resolve the shot's anchors on the routed layout, list where each key
//       lands, and report camera motion per frame: zoom (e-folds), pan (view
//       heights) and turn (degrees), each with its peak and its worst jolt
//       (frame-to-frame change in speed relative to the peak). Exits 1 when a
//       move breaks the limits below.
//   node tools/film/review.mjs viewer.zip shot.json --gates activity.json
//       Also list the busiest gates in the bake, ready to use as marks.
//   node tools/film/review.mjs viewer.zip shot.json --sheet out.png --activity activity.json [--frames 9]
//       Also build the film page and tile evenly spaced frames into one image.
import { spawnSync } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import viewer from "../viewer/node.cjs";
import { busiestGates } from "./director.mjs";

// Per-frame limits at 30 fps. Comfortable screen motion stays under about
// half a frame height per second; a smooth move's speed changes by a small
// share of its peak from one frame to the next.
const LIMITS = { zoom: 0.08, pan: 0.04, turn: 2.0, jolt: 0.2 };

const [bundle, shotFile, ...rest] = process.argv.slice(2);
if (!shotFile)
  throw Error(
    "Usage: node review.mjs viewer.zip shot.json [--gates activity.json] " +
      "[--sheet out.png --activity activity.json [--frames N]]",
  );
const option = (name) => {
  const i = rest.indexOf(name);
  return i >= 0 ? rest[i + 1] : undefined;
};
const { def, libraries } = viewer.readBundle(bundle);
const layout = viewer.parseLayout(def, libraries, true);
const shot = JSON.parse(await readFile(shotFile, "utf8"));
const fps = shot.fps ?? 30;
const { anchoredKey, cameraPath, pathMotion } = viewer.camera;
const anchors = viewer.layoutAnchors(layout);
const keys = shot.camera.map((k) => ("anchor" in k ? anchoredKey(k, layout, anchors) : k));
const path = cameraPath(keys);

const round = (v) => +v.toFixed(2);
console.log(`${shot.title ?? shotFile}: ${shot.duration}s at ${fps} fps on ${layout.name}`);
for (const k of path.keys.filter((k) => k.pos)) {
  const d = Math.hypot(...k.pos.map((v, i) => v - k.look[i]));
  console.log(
    `  ${k.t.toFixed(2).padStart(6)}s  ${(k.anchor ?? "at " + k.look.map(round).join(",")).padEnd(42)}` +
      ` ${round(d).toString().padStart(8)} µm${k.through ? "  (through)" : ""}`,
  );
}
const report = pathMotion(path, shot.duration, fps);
let failed = false;
console.log("\nMotion per frame (limit) — peak at frame, worst jolt at frame");
for (const name of ["zoom", "pan", "turn"]) {
  const r = report[name];
  const fast = r.peak > (LIMITS[name] * 30) / fps,
    rough = r.jolt > LIMITS.jolt;
  failed ||= fast || rough;
  console.log(
    `  ${name.padEnd(5)} ${r.peak.toFixed(3).padStart(7)} (${LIMITS[name]}) @${r.peakFrame}` +
      `   jolt ${r.jolt.toFixed(2)} (${LIMITS.jolt}) @${r.joltFrame}${fast ? "  TOO FAST" : ""}${rough ? "  NOT SMOOTH" : ""}`,
  );
}
console.log("  (Hard cuts read as jolts; ignore those at a cut.)");

const gates = option("--gates");
if (gates) {
  const bake = JSON.parse(await readFile(gates, "utf8"));
  console.log("\nBusiest gates:");
  for (const g of busiestGates(layout, bake))
    console.log(`  ${g.anchor}  ${g.master}  ${g.toggles} toggles at ${g.centre}`);
}

const sheet = option("--sheet");
if (sheet) {
  const activity = option("--activity");
  if (!activity) throw Error("--sheet needs --activity");
  const count = Number(option("--frames") ?? 9);
  const total = Math.round(shot.duration * fps);
  const frames = [...Array(count).keys()].map((i) => Math.round((i * (total - 1)) / (count - 1)));
  const work = await mkdtemp(join(tmpdir(), "film-review-"));
  try {
    const page = join(work, "shot.html");
    const run = (args, env = {}) => {
      const r = spawnSync(process.execPath, args, {
        stdio: "inherit",
        env: { ...process.env, ...env },
      });
      if (r.status !== 0) throw Error(args[0] + " failed");
    };
    run([fileURLToPath(new URL("build.mjs", import.meta.url)), bundle, activity, shotFile, page]);
    run(
      [
        fileURLToPath(new URL("../viewer/stills.mjs", import.meta.url)),
        page,
        sheet,
        frames.join(","),
      ],
      { CHROME_GPU: process.env.CHROME_GPU ?? "1" },
    );
    console.log("\nFrames " + frames.join(", ") + " → " + sheet);
  } finally {
    await rm(work, { recursive: true, force: true });
  }
}
process.exitCode = failed ? 1 : 0;
