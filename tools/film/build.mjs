// Pack one routed layout, its baked activity, a shot and the film runtime into
// a single HTML page that plays in a browser and exports frame by frame.
import { readFile, writeFile, rename } from "node:fs/promises";
import { gzipSync } from "node:zlib";
import { execFileSync } from "node:child_process";
import { resolve } from "node:path";

const [bundle, activityFile, editFile, output] = process.argv.slice(2);
if (!output) throw Error("Usage: node build.mjs viewer.zip activity.json shot.json film.html");
const entries = execFileSync("unzip", ["-Z1", resolve(bundle)], { encoding: "utf8" }).trim().split("\n");
const extract = name => execFileSync("unzip", ["-p", resolve(bundle), name], { encoding: "utf8", maxBuffer: 512 * 1024 ** 2 });
const files = [entries.find(f => f.endsWith(".def")), ...entries.filter(f => f.endsWith(".lef")).sort()].map(extract);
const pack = text => gzipSync(Buffer.from(text), { level: 9 }).toString("base64");
// A shot overrides tools/film/defaults.json; nested objects merge, arrays replace.
const merge = (base, over) => Object.fromEntries([...new Set([...Object.keys(base), ...Object.keys(over)])]
  .map(k => [k, k in over ? (isObject(base[k]) && isObject(over[k]) ? merge(base[k], over[k]) : over[k]) : base[k]]));
const isObject = v => v && typeof v === "object" && !Array.isArray(v);
const defaults = JSON.parse(await readFile(new URL("defaults.json", import.meta.url), "utf8"));
const shot = JSON.parse(await readFile(editFile, "utf8"));
const edit = merge(defaults, shot);
for (const key of ["width", "height", "fps", "duration", "time", "camera", "palette", "glow", "bloom"])
  if (!(key in edit)) throw Error(editFile + " is missing " + key);
const source = async path => readFile(new URL(path, import.meta.url), "utf8");
const scripts = await Promise.all(["../html/vendor/three.min.js", "../html/layout.js", "scene.js", "film.js"].map(source));
const json = value => JSON.stringify(value).replaceAll("<", "\\u003c");
const geometry = pack(JSON.stringify(files));
const activity = pack(await readFile(activityFile, "utf8"));
const page = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>${edit.title ?? "Die film"}</title>
<style>
html, body { margin: 0; background: #000; overflow: hidden; font: 13px Menlo, monospace; color: #d8d2c4; }
#film { position: fixed; inset: 0; width: 100vw; height: 100vh; object-fit: contain; }
#director { position: fixed; left: 12px; right: 12px; bottom: 12px; display: grid; gap: 6px;
  background: rgba(8, 10, 14, 0.82); padding: 10px 12px; border-radius: 6px; }
#director.collapsed textarea, #director.collapsed p { display: none; }
#director textarea { height: 84px; background: #0b0e12; color: inherit; border: 1px solid #333; font: inherit; }
#director p { margin: 0; opacity: 0.7; }
</style>
</head>
<body>
<canvas id="film"></canvas>
<div id="director" hidden>
  <output></output>
  <p>Space play · ←/→ step (Shift: 1 s) · C free camera (drag look, WASD fly, Q/E down/up, wheel speed) · K record key · H hide</p>
  <textarea spellcheck="false" placeholder="Recorded camera keys appear here"></textarea>
</div>
<script id="film-geometry" type="application/octet-stream">${geometry}</script>
<script id="film-activity" type="application/octet-stream">${activity}</script>
<script id="film-defaults" type="application/json">${json(defaults)}</script>
<script id="film-edit" type="application/json">${json(shot)}</script>
${scripts.map(s => "<script>" + s.replaceAll("</script", "<\\/script") + "</script>").join("\n")}
</body>
</html>
`;
await writeFile(output + ".tmp", page);
await rename(output + ".tmp", output);
console.log(output + ": " + (page.length / 1024 ** 2).toFixed(1) + " MiB");
