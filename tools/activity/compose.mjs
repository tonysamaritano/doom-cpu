// Compile a verified physical ZIP, a VCD, and an edit into a portable player.
import { createHash, randomUUID } from "node:crypto";
import { readFile, writeFile, rename, rm } from "node:fs/promises";
import { createReadStream } from "node:fs";
import { resolve } from "node:path";
import { execFileSync } from "node:child_process";
import layoutModule from "../html/layout.js";
const { parseLayout } = layoutModule;
import { readTrace } from "./trace.mjs";

const [bundle, vcd, editFile, output, receiptFile] = process.argv.slice(2);
if (!output) throw Error("Usage: node compose.mjs layout-viewer.zip trace.vcd edit.json output.html");
const edit = JSON.parse(await readFile(editFile, "utf8"));
const integer = Number.isSafeInteger;
if (!integer(edit.fps) || edit.fps < 1 || edit.fps > 120 ||
    !Array.isArray(edit.shots) || !edit.shots.length || typeof edit.scope !== "string" || typeof edit.design !== "string")
  throw Error("An edit requires a design, VCD scope, fps (1–120) and shots");
const names = new Set();
for (const shot of edit.shots) {
  if (typeof shot.title !== "string" || !integer(shot.from) || shot.from < 0 || !integer(shot.to) ||
      shot.to < shot.from || !integer(shot.frames) || shot.frames < 1 ||
      !Array.isArray(shot.signals) || !shot.signals.length || new Set(shot.signals).size !== shot.signals.length || shot.signals.some(s => typeof s !== "string" || !s))
    throw Error("Invalid title, trace range, frame count or signals in shot");
  if (shot.ticks && (!Array.isArray(shot.ticks) || shot.ticks.length !== shot.frames ||
      shot.ticks[0] !== shot.from || shot.ticks.at(-1) !== shot.to ||
      shot.ticks.some((t, i) => !integer(t) || (i > 0 && t < shot.ticks[i - 1]))))
    throw Error("Invalid frame ticks in " + shot.title);
  if (shot.view && (!Array.isArray(shot.view) || shot.view.length !== 4 || !shot.view.every(Number.isFinite) ||
      shot.view[2] <= shot.view[0] || shot.view[3] <= shot.view[1])) throw Error("Invalid view in " + shot.title);
  shot.signals.forEach(s => names.add(s));
}
const entries = execFileSync("unzip", ["-Z1", resolve(bundle)], { encoding: "utf8" }).trim().split("\n");
const defs = entries.filter(f => f.endsWith(".def"));
const lefs = entries.filter(f => f.endsWith(".lef"));
if (defs.length !== 1 || !lefs.length) throw Error("Expected one DEF and its LEFs");
function extract(name) {
  if (!/^[\w./-]+$/.test(name) || name.startsWith("-")) throw Error("Unsupported bundle entry: " + name);
  return execFileSync("unzip", ["-p", resolve(bundle), name], { encoding: "utf8", maxBuffer: 512 * 1024 ** 2 });
}
const def = extract(defs[0]);
const trace = await readTrace(vcd, edit.scope, names, Math.max(...edit.shots.map(s => s.to)));
function bitKey(channel, offset) {
  if (channel.keys) return channel.keys[offset];
  if (channel.width === 1) return channel.name;
  const bit = channel.left + Math.sign(channel.right - channel.left) * offset;
  return channel.name + "[" + bit + "]";
}
const selectedNets = new Set();
for (const c of trace.channels.values())
  for (let i = 0; i < c.width; ++i) selectedNets.add(bitKey(c, i));
const libraries = lefs.map(extract);
const layout = parseLayout(def, libraries, selectedNets);
const contentHash = text => createHash("sha256").update(text).digest("hex");
if (layout.name !== edit.design) throw Error("Expected design " + edit.design + ", got " + layout.name);
if (edit.shots.some(s => s.to > trace.end)) throw Error("A shot extends beyond the VCD");
const nets = new Map();
for (const [name, special, segments] of layout.nets) {
  if (special || !segments.length) continue;
  const key = name.replace(/\\([\[\]])/g, "$1");
  if (nets.has(key)) throw Error("Ambiguous DEF net: " + key);
  nets.set(key, segments);
}
for (const channel of trace.channels.values()) {
  channel.bits = [];
  for (let offset = 0; offset < channel.width; ++offset) {
    const key = bitKey(channel, offset);
    const segments = nets.get(key);
    if (segments) channel.bits.push({ offset, key, segments, terminals: layout.terminals.get(key) });
  }
  if (!channel.bits.length) throw Error("No routed DEF wire for " + channel.name);
  console.log(channel.name + ": " + channel.bits.length + "/" + channel.width + " bits routed");
}
async function digest(path) {
  const hash = createHash("sha256");
  for await (const chunk of createReadStream(path)) hash.update(chunk);
  return hash.digest("hex");
}
const data = { format: "doom-cpu.activity.v1", edit, geometry: { def: contentHash(def), lefs: libraries.map(contentHash).sort() }, timescale: trace.timescale, die: layout.die, cells: layout.cells.map(c => c.slice(2)),
  channels: [...trace.channels.values()], sources: { bundle: await digest(bundle), vcd: await digest(vcd) } };
if (receiptFile) {
  const receipt = JSON.parse(await readFile(receiptFile, "utf8"));
  for (const key of ["bundle", "vcd"]) {
    if (receipt[key] !== data.sources[key]) throw Error("Capture provenance mismatch: " + key);
  }
  data.capture = { mapped: receipt.mapped, liberty: receipt.liberty };
}
for (const [key, expected] of Object.entries(edit.sha256 ?? {})) {
  if (data.sources[key] !== expected) throw Error("Input digest mismatch: " + key);
}
const template = await readFile(new URL("player.html", import.meta.url), "utf8");
const player = (await Promise.all(["../html/activity-time.js", "player.js"].map(name =>
  readFile(new URL(name, import.meta.url), "utf8")))).join("\n");
const tmp = output + "." + randomUUID() + ".tmp";
try {
  await writeFile(tmp, template.replace("/*PLAYER*/", () => player)
    .replace("/*DATA*/", () => JSON.stringify(data).replaceAll("<", "\\u003c")));
  await rename(tmp, output);
} finally { await rm(tmp, { force: true }); }
