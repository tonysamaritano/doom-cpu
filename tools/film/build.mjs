// Pack the physical viewer, one routed layout, baked activity and an edit
// into a self-contained film page that plays in a browser or exports frames.
import { readFile, writeFile, rename } from "node:fs/promises";
import { gzipSync } from "node:zlib";
import { execFileSync } from "node:child_process";
import { resolve } from "node:path";

const [bundle, activityFile, editFile, output] = process.argv.slice(2);
if (!output) throw Error("Usage: node build.mjs viewer.zip activity.json edit.json film.html");
const html = new URL("../html/", import.meta.url);
const entries = execFileSync("unzip", ["-Z1", resolve(bundle)], { encoding: "utf8" }).trim().split("\n");
const extract = name => execFileSync("unzip", ["-p", resolve(bundle), name], { encoding: "utf8", maxBuffer: 512 * 1024 ** 2 });
const files = [entries.find(f => f.endsWith(".def")), ...entries.filter(f => f.endsWith(".lef")).sort()].map(extract);
const pack = value => gzipSync(Buffer.from(typeof value === "string" ? value : JSON.stringify(value)), { level: 9 }).toString("base64");
const edit = JSON.parse(await readFile(editFile, "utf8"));
let page = await readFile(new URL("index.html", html), "utf8");
page = page.replace('<link rel="stylesheet" href="style.css">', () => "");
let scripts = "";
for (const [, src] of page.matchAll(/<script defer src="([^"]+)"><\/script>/g))
  scripts += "<script>" + await readFile(new URL(src, html), "utf8") + "</script>\n";
page = page.replace(/\s*<script defer src="[^"]+"><\/script>/g, "");
const css = `<style>html,body{margin:0;background:#000;overflow:hidden}body>header,body>form,main{position:absolute;left:-99999px;visibility:hidden}
#film{position:fixed;inset:0;width:100vw;height:100vh;object-fit:contain;background:#000}</style>`;
const film = await readFile(new URL("film.js", import.meta.url), "utf8");
const activity = pack(await readFile(activityFile, "utf8"));
page = page.replace("</head>", () => css + "\n</head>")
  .replace(/<title>[^<]*<\/title>/, () => "<title>" + edit.title + "</title>")
  .replace("</body>", () => `<canvas id="film"></canvas>
<script id="film-geometry" type="application/octet-stream">${pack(files)}</script>
<script id="film-activity" type="application/octet-stream">${activity}</script>
<script id="film-edit" type="application/json">${JSON.stringify(edit).replaceAll("<", "\\u003c")}</script>
${scripts}<script>${film}</script>
</body>`);
await writeFile(output + ".tmp", page);
await rename(output + ".tmp", output);
console.log(output + ": " + (page.length / 1024 ** 2).toFixed(1) + " MiB");
