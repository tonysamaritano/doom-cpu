// Two independent native shots. Their shared shot boundary is the metal10 engraving.
import { Shot, mark, writeShot } from "../director.mjs";
const args = process.argv.slice(2);
const option = (key, fallback) => (args.includes(key) ? args[args.indexOf(key) + 1] : fallback);
const chip = option("--chip", "rd32i");
if (!args[0] || !["rd32i", "tp1"].includes(chip))
  throw Error(
    "Usage: node after-dark.mjs out.json --chip rd32i|tp1 [--duration seconds] [--clean] [--master]",
  );
const tp = chip === "tp1";
const seconds = tp ? 13 : 10;
const factor = Number(option("--duration", seconds)) / seconds;
if (!(factor > 0 && Number.isFinite(factor))) throw Error("Expected positive duration");
const scope = args.includes("--clean") ? 0 : 1;
const master = args.includes("--master");
const shot = new Shot({
  title: "After Dark · " + chip.toUpperCase(),
  width: master ? 3840 : 1280,
  height: master ? 2160 : 720,
  fps: master ? 60 : 30,
  trace: { from: 0, to: tp ? 639 : 79 },
  time: (tp
    ? [
        [0, 287],
        [3.3, 320],
        [10.3, 381],
        [13, 415],
      ]
    : [
        [0, 0],
        [10, 79],
      ]
  ).map(([t, v]) => [t * factor, v]),
});
function frame(x, y, z, distance, elevation, azimuth, explode, dieLight, texel = 0) {
  return mark([x, y, z], {
    distance,
    elevation,
    azimuth,
    explode,
    dieLight,
    texel,
    fov: 34,
    scope,
  });
}
const logo = frame(tp ? 1300 : 483.6, tp ? 2171.2 : 490.8, 34, 546, 75, -4, 0, 0.36);
if (tp) {
  shot
    .open({ ...logo, mode: "die" })
    .move(frame(1300, 1240, 36, 1650, 50, -16, 0.08, 0.56, 1), 3.6 * factor)
    .move(frame(1300, 1300, 310, 4150, 18, 14, 1, 0.77, 1), 4 * factor)
    .move(frame(1300, 1300, 50, 5600, 52, 23, 0, 0.96, 0), 4.5 * factor)
    .hold(0.9 * factor, { scope: 0 });
} else {
  shot
    .open({ ...frame(250, -10, 28, 435, 12, -39, 0, 0), mode: "die" })
    .move(frame(400, 400, 0, 1750, 48, 20, 0, 0.14), 3.8 * factor)
    .move(frame(405, 400, 103, 1450, 18, 4, 1, 0.24), 3 * factor)
    .move(logo, 3.2 * factor);
}
await writeShot(args[0], shot);
