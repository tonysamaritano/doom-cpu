// Bake routed-net activity for a die film from the gate-level capture.
//
// Every DEF signal net whose name appears in the VCD scope takes its traced
// value. Nets the router or clock-tree synthesis inserted after mapping have no
// VCD declaration; a net driven by a buffer or inverter inherits the value of
// that cell's input net, which covers the clock tree and repair buffers.
import { readFile, writeFile, rename, rm } from "node:fs/promises";
import { randomUUID } from "node:crypto";
import layoutModule from "../html/layout.js";
import { readBundle, digest } from "../activity/inputs.mjs";
import { scanVcd } from "../activity/trace.mjs";
import { STAGE_NAMES, pipelineStages, pipelineOccupancy } from "./stages.mjs";

const [bundle, vcd, output, fromText, toText, scope = "TOP.risc_doom_core", receiptFile] = process.argv.slice(2);
if (!toText) throw Error("Usage: node bake.mjs viewer.zip capture.vcd activity.json from-tick to-tick [scope] [capture-source.json]");
const from = Number(fromText), to = Number(toText);
if (!Number.isSafeInteger(from) || !Number.isSafeInteger(to) || from < 0 || to <= from)
  throw Error("Expected an increasing tick window");

const sources = { bundle: await digest(bundle), vcd: await digest(vcd), scope };
if (receiptFile) {
  const receipt = JSON.parse(await readFile(receiptFile, "utf8"));
  if (receipt.bundle !== sources.bundle || receipt.vcd !== sources.vcd) throw Error("Capture provenance mismatch");
  const { mapped, liberty, harness, run, log } = receipt;
  sources.capture = { mapped, liberty, harness, run, log };
}
const { def, libraries } = readBundle(bundle);
const layout = layoutModule.parseLayout(def, libraries, true);
// Logical equivalences for Nangate45 post-mapping buffer insertion.
function bufferFunction(master) {
  if (/^(BUF|CLKBUF)_X\d+$/.test(master)) return "same";
  if (/^INV_X\d+$/.test(master)) return "invert";
  return null;
}

const cellIndex = new Map(layout.cells.map((cell, i) => [cell[0], i]));
const netIndex = new Map(), driver = new Map(), inputsOf = new Map();
layout.nets.forEach(([name, special], index) => {
  if (special) return;
  const key = name.replace(/\\([\[\]])/g, "$1");
  if (netIndex.has(key)) throw Error("Ambiguous physical net: " + key);
  netIndex.set(key, index);
  for (const [terminal,,, role] of layout.terminals.get(key)) {
    const slash = terminal.lastIndexOf("/");
    const cell = slash < 0 ? undefined : cellIndex.get(terminal.slice(0, slash));
    if (cell === undefined) continue;
    if (role === "source") driver.set(index, cell);
    else if (role === "cell") {
      if (!inputsOf.has(cell)) inputsOf.set(cell, []);
      inputsOf.get(cell).push(index);
    }
  }
});

const traced = new Map();
const readoutNames = ["clk", "reset", "retire_valid", "retire_pc", "wb_write", "wb_rd", "wb_data", "imem_req_addr"];
const readouts = new Map();
const live = {};
const retirements = [];
let prior, sampleTick = -1;
const { end } = await scanVcd(vcd, scope, to, channel => {
  const { name, width, keys, left, right } = channel;
  if (readoutNames.includes(name)) readouts.set(name, { initial: null, events: [] });
  channel.bits = Array.from({ length: width }, (_, i) => {
    const key = keys?.[i] ?? (width === 1 ? name : name + "[" + (left + Math.sign(right-left)*i) + "]");
    const index = netIndex.get(key);
    if (index !== undefined && !traced.has(index)) traced.set(index, { value: null, last: null, toggles: [] });
    return index;
  });
  return readouts.has(name) || channel.bits.some(i => i !== undefined);
}, (channel, time, value) => {
  if (sampleTick !== time) { prior = { ...live }; sampleTick = time; }
  const r = readouts.get(channel.name);
  if (r) {
    if (/[xz]/.test(value)) throw Error("Unknown film readout " + channel.name + " at tick " + time);
    const number = parseInt(value, 2);
    live[channel.name] = number;
    if (time <= from) r.initial = number;
    else r.events.push([time - from, number]);
    // The core harness checks retirement before the rising edge. Capture all
    // simultaneous fields from the preceding sample, including consecutive commits.
    if (channel.name === "clk" && prior.clk === 0 && number === 1 && prior.retire_valid && !prior.reset) {
      if (time <= from) retirements.length = 0;
      retirements.push({ at: time - from, pc: prior.retire_pc, write: prior.wb_write, rd: prior.wb_rd, data: prior.wb_data });
    }
  }
  channel.bits.forEach((index, i) => {
    if (index === undefined) return;
    const n = traced.get(index);
    const bit = value[i];
    if (bit !== "0" && bit !== "1") throw Error("Binary film requires a known value for " + channel.name + " at tick " + time);
    const next = Number(bit);
    if (time <= from) n.value = next;
    else if (n.last !== next) n.toggles.push(time);
    n.last = next;
  });
});
if (end < to) throw Error("Film window exceeds the captured VCD");
if (!traced.size) throw Error("No mapped signals in VCD scope " + scope);
for (const n of traced.values()) if (n.value === null) throw Error("Missing initial net value in film window");

// Propagate through buffer and inverter chains until no net changes.
const derived = new Map();
const valueOf = index => traced.get(index) ?? derived.get(index);
for (let changed = true; changed;) {
  changed = false;
  for (const [index, cell] of driver) {
    if (valueOf(index)) continue;
    const kind = bufferFunction(layout.cells[cell][1]);
    const source = kind && inputsOf.get(cell)?.length === 1 && valueOf(inputsOf.get(cell)[0]);
    if (!source) continue;
    derived.set(index, { value: kind === "invert" ? 1 - source.value : source.value,
      toggles: source.toggles, derived: true });
    changed = true;
  }
}

const nets = [];
const clock = [];
let toggles = 0;
for (const [index, net] of [...traced, ...derived].sort((a, b) => a[0] - b[0])) {
  if (!layout.nets[index][2].length) continue;
  nets.push([index, net.value, net.toggles.map(t => t - from), driver.get(index) ?? -1]);
  toggles += net.toggles.length;
  if (/^clk$|clknet_/.test(layout.nets[index][0])) clock.push(index);
}
// Pipeline stages of the routed cells, and the instruction in each stage.
const stages = pipelineStages(layout);
const valueAt = (index, tick) => {
  const n = traced.get(index);
  if (!n) return undefined;
  let flips = 0;
  for (const t of n.toggles) { if (t > tick) break; flips++; }
  return n.value ^ (flips & 1);
};
const clk = readouts.get("clk");
const edges = clk ? clk.events.filter(([, v]) => v === 1).map(([t]) => t + from) : [];
const pipeline = pipelineOccupancy((name, tick) => {
  const index = netIndex.get(name);
  return index === undefined ? undefined : valueAt(index, tick);
}, edges)?.map(([edge, ...slots]) => [edge - from, ...slots]) ?? null;

const routed = layout.nets.filter(n => !n[1] && n[2].length).length;
const result = { format: "doom-cpu.film-activity.v3", sources, retirements, design: layout.name, from, to, nets, clock,
  readouts: Object.fromEntries(readouts),
  stages: { names: STAGE_NAMES, cells: [...stages.cells], nets: [...stages.nets], counts: stages.counts },
  pipeline };
const temp = output + "." + randomUUID() + ".tmp";
try {
  await writeFile(temp, JSON.stringify(result));
  await rename(temp, output);
} finally { await rm(temp, { force: true }); }
console.log(`${nets.length}/${routed} routed signal nets animated (${traced.size} traced, ` +
  `${derived.size} through buffers), ${toggles} toggles in ticks ${from}-${to}`);
console.log("Pipeline stages: " + Object.entries(stages.counts).map(([k, v]) => k + " " + v).join(", ") +
  (stages.unclassified.length ? "; unclassified registers: " + stages.unclassified.slice(0, 8).join(" ") : "") +
  (pipeline ? "; " + pipeline.length + " cycles of stage occupancy" : "; no stage occupancy readouts"));
