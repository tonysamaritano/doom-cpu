// Render authored frames through the same Chromium export path as the MP4.
import { spawnSync } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const [page, sheet, list] = process.argv.slice(2);
if (!page || !sheet || !/^\d+(,\d+)*$/.test(list ?? "") || !sheet.endsWith(".png"))
  throw Error("Usage: node stills.mjs film.html sheet.png 0,120,240");
const frames = list.split(",").map(Number);
const destination = resolve(sheet);
await mkdir(dirname(destination), { recursive: true });
const dir = await mkdtemp(join(dirname(destination), ".stills-"));
function run(executable, args, options) {
  const result = spawnSync(executable, args, { stdio: ["pipe", "inherit", "inherit"], ...options });
  if (result.error) throw result.error;
  if (result.status !== 0)
    throw Error(executable + " exited with " + (result.signal ?? result.status));
}
try {
  const exporter = fileURLToPath(new URL("../activity/export.mjs", import.meta.url));
  run(process.execPath, [exporter, page, dir + "/"], { env: { ...process.env, FRAMES: list } });
  const columns = Math.min(3, frames.length);
  const filter =
    "scale=540:-2,tile=" +
    columns +
    "x" +
    Math.ceil(frames.length / columns) +
    ":padding=4:color=black";
  const images = [];
  for (const frame of frames)
    images.push(await readFile(join(dir, "frame-" + String(frame).padStart(5, "0") + ".png")));
  run(
    "ffmpeg",
    [
      "-loglevel",
      "error",
      "-y",
      "-f",
      "image2pipe",
      "-i",
      "pipe:0",
      "-vf",
      filter,
      "-frames:v",
      "1",
      destination,
    ],
    { input: Buffer.concat(images) },
  );
  console.log(destination);
} finally {
  await rm(dir, { recursive: true, force: true });
}
