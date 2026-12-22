// Render every authored frame in Chromium and stream it to a silent H.264 MP4.
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rename, rm } from "node:fs/promises";
import { randomUUID } from "node:crypto";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const [input, output] = process.argv.slice(2);
if (!output) throw Error("Usage: node export.mjs compiled-clip.html output.mp4");
const chrome =
  process.env.CHROME ||
  (process.platform === "darwin"
    ? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    : "chromium");
const profile = await mkdtemp(join(tmpdir(), "circuit-clip-"));
const temporary = output + "." + randomUUID() + ".mp4";
// Software WebGL (SwiftShader) is the portable default; CHROME_GPU=1 uses the
// host GPU, which is far faster for die films.
const gpu =
  process.env.CHROME_GPU === "1"
    ? process.platform === "darwin"
      ? ["--use-angle=metal", "--enable-gpu"]
      : ["--enable-gpu"]
    : ["--disable-gpu", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"];
// CRF sets x264 quality (default 18; 10–12 for an editing master).
// FRAMES=0,90,180 renders only those frames as PNGs into a directory (an
// output path ending in "/").
const only = process.env.FRAMES?.split(",").map(Number);
const stills = output.endsWith("/");
if (only && !stills) throw Error("FRAMES writes PNGs: give an output directory ending in /");
const browser = spawn(
  chrome,
  [
    "--headless",
    ...gpu,
    "--disable-background-networking",
    "--no-first-run",
    "--remote-debugging-pipe",
    "--user-data-dir=" + profile,
  ],
  { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] },
);
const pending = new Map();
let seq = 0,
  buffer = "",
  encoder,
  encoded,
  stopped;
function stop(error) {
  stopped = error;
  for (const waiter of pending.values()) waiter.reject(error);
  pending.clear();
}
browser.on("error", stop);
browser.on("exit", (code) => stop(Error("Chromium exited: " + code)));
browser.stdio[3].on("error", stop);
browser.stdio[4].setEncoding("utf8").on("data", (data) => {
  buffer += data;
  let end;
  while ((end = buffer.indexOf("\0")) >= 0) {
    const msg = JSON.parse(buffer.slice(0, end));
    buffer = buffer.slice(end + 1);
    const waiter = pending.get(msg.id);
    if (!waiter) continue;
    pending.delete(msg.id);
    if (msg.error) waiter.reject(Error(msg.error.message));
    else waiter.resolve(msg.result);
  }
});
function call(method, params, sessionId) {
  if (stopped) throw stopped;
  const id = ++seq;
  return new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    browser.stdio[3].write(JSON.stringify({ id, sessionId, method, params }) + "\0");
  });
}
async function renderOutput() {
  const { targetId } = await call("Target.createTarget", { url: "about:blank" });
  const { sessionId } = await call("Target.attachToTarget", { targetId, flatten: true });
  await call("Page.enable", {}, sessionId);
  const url = /^https?:/.test(input) ? new URL(input) : pathToFileURL(resolve(input));
  const parameters = new URLSearchParams(url.hash.slice(1));
  parameters.set("export", "");
  url.hash = parameters.toString();
  const nav = await call("Page.navigate", { url: url.href }, sessionId);
  if (nav.errorText) throw Error(nav.errorText);
  async function evaluate(expression) {
    const r = await call("Runtime.evaluate", { expression, returnByValue: true }, sessionId);
    if (r.exceptionDetails)
      throw Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text);
    return r.result.value;
  }
  let meta;
  for (let attempt = 0; attempt < 1200 && !meta; ++attempt) {
    meta = await evaluate("window.circuitClip && [circuitClip.count, circuitClip.fps]");
    const failure = await evaluate("document.body?.dataset.filmError");
    if (failure)
      throw Error(
        /WebGL/.test(failure) && process.env.CHROME_GPU !== "1"
          ? failure +
              "\nNo WebGL context in software rendering: set CHROME_GPU=1 to use the host GPU."
          : failure,
      );
    if (!meta) await new Promise((done) => setTimeout(done, 50));
  }
  if (!meta) throw Error("The file did not initialize a circuit clip");
  const [count, fps] = meta;
  const frameCanvas = "(circuitClip.canvas || document.querySelector('canvas'))";
  if (stills) {
    const { writeFile, mkdir } = await import("node:fs/promises");
    if (only?.some((f) => !Number.isSafeInteger(f) || f < 0 || f >= count))
      throw Error("Invalid still frame index");
    await mkdir(output, { recursive: true });
    for (const f of only ?? Array.from({ length: count }, (_, i) => i)) {
      const png = await evaluate(
        "circuitClip.render(" + f + ");" + frameCanvas + ".toDataURL('image/png')",
      );
      await writeFile(
        join(output, "frame-" + String(f).padStart(5, "0") + ".png"),
        Buffer.from(png.slice(png.indexOf(",") + 1), "base64"),
      );
    }
    console.log((only?.length ?? count) + " stills: " + output);
    return;
  }
  encoder = spawn(
    "ffmpeg",
    [
      "-hide_banner",
      "-loglevel",
      "error",
      "-f",
      "image2pipe",
      "-framerate",
      String(fps),
      "-i",
      "pipe:0",
      "-an",
      "-c:v",
      "libx264",
      "-crf",
      process.env.CRF ?? "18",
      "-preset",
      process.env.X264_PRESET ?? "slow",
      "-pix_fmt",
      "yuv420p",
      "-movflags",
      "+faststart",
      temporary,
    ],
    { stdio: ["pipe", "ignore", "inherit"] },
  );
  encoded = once(encoder, "close");
  encoded.catch(() => {});
  encoder.stdin.on("error", () => {});
  const started = Date.now();
  for (let f = 0; f < count; ++f) {
    const png = await evaluate(
      "circuitClip.render(" + f + ");" + frameCanvas + ".toDataURL('image/png')",
    );
    if (f % 60 === 59)
      console.log(
        "frame " +
          (f + 1) +
          "/" +
          count +
          " · " +
          ((Date.now() - started) / (f + 1)).toFixed(0) +
          " ms/frame",
      );
    const bytes = Buffer.from(png.slice(png.indexOf(",") + 1), "base64");
    await new Promise((done, fail) =>
      encoder.stdin.write(bytes, (err) => (err ? fail(err) : done())),
    );
  }
  encoder.stdin.end();
  const [status] = await encoded;
  if (status !== 0) throw Error("FFmpeg failed: " + status);
  await rename(temporary, output);
  console.log(count + " frames at " + fps + " fps: " + output);
}
try {
  await renderOutput();
} finally {
  encoder?.stdin.destroy();
  encoder?.kill();
  await encoded?.catch(() => {});
  const closed =
    browser.exitCode === null && !browser.signalCode && browser.pid ? once(browser, "close") : null;
  browser.kill();
  if (closed) await closed;
  await rm(profile, { recursive: true, force: true, maxRetries: 3 });
  await rm(temporary, { force: true });
}
