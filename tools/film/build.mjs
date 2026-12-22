// Pack one routed layout, its baked activity, a shot and the film runtime into
// a single HTML page that plays in a browser and exports frame by frame. A
// lineup shot (kind "lineup") instead packs every chip bundle it lists:
//   node build.mjs viewer.zip activity.json shot.json film.html
//   node build.mjs lineup.json film.html
import { readFile, writeFile, rename, rm } from "node:fs/promises";
import { randomUUID } from "node:crypto";
import viewer from "../viewer/node.cjs";
const {
  readBundle,
  digest,
  packEmbedded: pack,
  resolveFilmShot,
  resolveLineupShot,
  modules,
  source,
} = viewer;

const args = process.argv.slice(2);
const lineup = args.length === 2;
const [bundle, activityFile, editFile, output] = lineup ? [null, null, ...args] : args;
if (!output)
  throw Error(
    "Usage: node build.mjs viewer.zip activity.json shot.json film.html | lineup.json film.html",
  );
const defaults = JSON.parse(await readFile(new URL("defaults.json", import.meta.url), "utf8"));
const shot = JSON.parse(await readFile(editFile, "utf8"));
const blocks = [];
let edit;
if (lineup) {
  if (!Array.isArray(shot.bundles) || !shot.bundles.length)
    throw Error("A lineup shot lists its bundles");
  edit = resolveLineupShot(defaults, shot, shot.bundles.length);
  shot.bundles.forEach((file, i) => {
    const { def, libraries } = readBundle(file);
    blocks.push(["film-geometry-" + i, pack(JSON.stringify([def, ...libraries]))]);
  });
} else {
  const { def, libraries } = readBundle(bundle);
  const activityText = await readFile(activityFile, "utf8");
  const baked = JSON.parse(activityText);
  if (baked.sources?.bundle !== (await digest(bundle)))
    throw Error("Activity belongs to a different physical bundle");
  const needsLayout = shot.camera?.some((k) => "anchor" in k || "io" in k);
  edit = resolveFilmShot(
    defaults,
    shot,
    baked,
    needsLayout ? viewer.parseLayout(def, libraries, true) : undefined,
  );
  blocks.push(
    ["film-geometry", pack(JSON.stringify([def, ...libraries]))],
    ["film-activity", pack(activityText)],
  );
}
// The film page runs the viewer's scripts, in the order modules.js declares.
const scripts = [
  ...modules.model,
  ...modules.core,
  ...(lineup ? modules.lineup : modules.film),
].map(source);
const json = (value) => JSON.stringify(value).replaceAll("<", "\\u003c");
// Tony Builds Things type (tools/viewer/fonts/provenance.json): Archivo for
// display and JetBrains Mono for tags, inlined so export never waits on a network.
const font = async (
  family,
  file,
  weight,
  stretch = "",
) => `@font-face { font-family: '${family}'; font-weight: ${weight};${stretch}
  src: url(data:font/woff2;base64,${(await readFile(new URL("../viewer/fonts/" + file, import.meta.url))).toString("base64")}) format('woff2'); }`;
const fonts = [
  await font("Archivo", "archivo-latin.woff2", "100 900", " font-stretch: 62% 125%;"),
  await font("JetBrains Mono", "jetbrains-mono-latin.woff2", "400 600"),
].join("\n");
// The standalone page carries a copy of the runtime, Three.js and both fonts.
const licenses = [
  "../../LICENSE",
  "vendor/LICENSE-three.txt",
  "fonts/archivo-OFL.txt",
  "fonts/jetbrainsmono-OFL.txt",
]
  .map(source)
  .join("\n");
const page = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<script type="text/plain" id="licenses">${licenses.replaceAll("</script", "<\\/script")}</script>
<title>${String(edit.title ?? "Die film")
  .replaceAll("&", "&amp;")
  .replaceAll("<", "&lt;")}</title>
<style>
${fonts}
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
${blocks.map(([id, data]) => `<script id="${id}" type="application/octet-stream">${data}</script>`).join("\n")}
<script id="film-defaults" type="application/json">${json(defaults)}</script>
<script id="film-edit" type="application/json">${json(shot)}</script>
${scripts.map((s) => "<script>" + s.replaceAll("</script", "<\\/script") + "</script>").join("\n")}
</body>
</html>
`;
const temp = output + "." + randomUUID() + ".tmp";
try {
  await writeFile(temp, page);
  await rename(temp, output);
} finally {
  await rm(temp, { force: true });
}
console.log(output + ": " + (page.length / 1024 ** 2).toFixed(1) + " MiB");
