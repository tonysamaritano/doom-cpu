// Pack one routed layout, its baked activity, a shot and the film runtime into
// a single HTML page that plays in a browser and exports frame by frame.
import { readFile, writeFile, rename, rm } from "node:fs/promises";
import { gzipSync } from "node:zlib";
import { randomUUID } from "node:crypto";
import { readBundle, digest } from "../activity/inputs.mjs";
import shotModule from "./shot.js";

const [bundle, activityFile, editFile, output] = process.argv.slice(2);
if (!output) throw Error("Usage: node build.mjs viewer.zip activity.json shot.json film.html");
const { def, libraries } = readBundle(bundle);
const files = [def, ...libraries];
const pack = text => gzipSync(Buffer.from(text), { level: 9 }).toString("base64");
const defaults = JSON.parse(await readFile(new URL("defaults.json", import.meta.url), "utf8"));
const shot = JSON.parse(await readFile(editFile, "utf8"));
const activityText = await readFile(activityFile, "utf8");
const baked = JSON.parse(activityText);
if (baked.sources?.bundle !== await digest(bundle)) throw Error("Activity belongs to a different physical bundle");
const edit = shotModule.resolveFilmShot(defaults, shot, baked);
const source = async path => readFile(new URL(path, import.meta.url), "utf8");
const scripts = await Promise.all(["../html/vendor/three.min.js", "../html/layout.js", "shot.js", "nangate45.js", "scene.js", "film.js"].map(source));
const json = value => JSON.stringify(value).replaceAll("<", "\\u003c");
const geometry = pack(JSON.stringify(files));
const activity = pack(activityText);
const page = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>${String(edit.title ?? "Die film").replaceAll("&", "&amp;").replaceAll("<", "&lt;")}</title>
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
const temp = output + "." + randomUUID() + ".tmp";
try {
  await writeFile(temp, page);
  await rename(temp, output);
} finally { await rm(temp, { force: true }); }
console.log(output + ": " + (page.length / 1024 ** 2).toFixed(1) + " MiB");
