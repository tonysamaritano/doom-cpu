// Bake routed-net activity for a die film from the gate-level capture.
//
// Every DEF signal net whose name appears in the VCD scope takes its traced
// value. Nets the router or clock-tree synthesis inserted after mapping have no
// VCD declaration; a net driven by a buffer or inverter inherits the value of
// that cell's input net, which covers the clock tree and repair buffers.
import { createReadStream } from "node:fs";
import { readFile, writeFile } from "node:fs/promises";
import { createInterface } from "node:readline";
import { execFileSync } from "node:child_process";
import { resolve } from "node:path";
import layoutModule from "../html/layout.js";
const { parseLayout } = layoutModule;

const [bundle, vcd, output, fromText, toText, scope = "TOP.risc_doom_core"] = process.argv.slice(2);
if (!toText) throw Error("Usage: node bake.mjs viewer.zip capture.vcd activity.json from-tick to-tick [scope]");
const from = Number(fromText), to = Number(toText);
if (!Number.isSafeInteger(from) || !Number.isSafeInteger(to) || from < 0 || to <= from)
  throw Error("Expected an increasing tick window");

const entries = execFileSync("unzip", ["-Z1", resolve(bundle)], { encoding: "utf8" }).trim().split("\n");
const extract = name => execFileSync("unzip", ["-p", resolve(bundle), name],
  { encoding: "utf8", maxBuffer: 512 * 1024 ** 2 });
const defName = entries.find(f => f.endsWith(".def"));
const def = extract(defName);
const lefs = entries.filter(f => f.endsWith(".lef")).map(extract);
const layout = parseLayout(def, lefs);

// Pin directions and the cells that pass a single input through unchanged.
const directions = new Map();
for (const lef of lefs) {
  for (const [, macro, body] of lef.matchAll(/^MACRO\s+(\S+)\s*$([\s\S]*?)^END\s+\1\s*$/gm)) {
    const pins = new Map();
    for (const [, pin, details] of body.matchAll(/^\s*PIN\s+(\S+)\s*$([\s\S]*?)^\s*END\s+\1\s*$/gm))
      pins.set(pin, details.match(/\bDIRECTION\s+(\w+)/)?.[1]);
    directions.set(macro, pins);
  }
}
const passThrough = master => /^(BUF|CLKBUF)_X\d+$/.test(master) ? "same" :
  /^INV_X\d+$/.test(master) ? "invert" : null;

const cellIndex = new Map(layout.cells.map((cell, index) => [cell[0], index]));
const netIndex = new Map();
layout.nets.forEach(([name, special], index) => {
  if (!special) netIndex.set(name.replace(/\\([\[\]])/g, "$1"), index);
});
// DEF connectivity: the driving cell of each net and each cell's input nets.
const driver = new Map();
const inputsOf = new Map();
const netSection = def.slice(def.indexOf("\nNETS "), def.indexOf("\nEND NETS"));
for (const row of netSection.split(/\n\s*-\s+/).slice(1)) {
  const name = row.split(/\s+/)[0].replace(/\\([\[\]])/g, "$1");
  const index = netIndex.get(name);
  if (index === undefined) continue;
  for (const [, inst, pin] of row.split("+", 1)[0].matchAll(/\(\s+(\S+)\s+(\S+)\s+\)/g)) {
    if (inst === "PIN") continue;
    const cell = cellIndex.get(inst);
    if (cell === undefined) continue;
    const direction = directions.get(layout.cells[cell][1])?.get(pin);
    if (direction === "OUTPUT") driver.set(index, cell);
    else if (direction === "INPUT") {
      if (!inputsOf.has(cell)) inputsOf.set(cell, []);
      inputsOf.get(cell).push(index);
    }
  }
}

// Stream the VCD and keep value changes inside the window for mapped nets.
const traced = new Map();  // net index -> { value, toggles[] }
const byId = new Map();
// Architectural readouts for captions come from the same trace.
const readoutNames = ["reset", "retire_valid", "retire_pc", "wb_write", "wb_rd", "wb_data", "imem_req_addr"];
const readouts = new Map();
const readoutIds = new Map();
const hierarchy = [];
let header = true, directive = "", time = 0;
const lines = createInterface({ input: createReadStream(vcd), crlfDelay: Infinity });
const level = v => v === "1" ? 1 : 0;
function apply(index, value) {
  const net = traced.get(index);
  if (time <= from) { net.value = value; return; }
  if (net.last !== value) { net.toggles.push(time); }
  net.last = value;
}
for await (const raw of lines) {
  const line = raw.trim();
  if (header) {
    directive += " " + line;
    let end;
    while ((end = directive.search(/\s\$end(?=\s|$)/)) >= 0) {
      const [command, ...args] = directive.slice(0, end).trim().split(/\s+/);
      directive = directive.slice(end + 5);
      if (command === "$scope") hierarchy.push(args[1]);
      if (command === "$upscope") hierarchy.pop();
      if (command === "$enddefinitions") header = false;
      if (command !== "$var" || hierarchy.join(".") !== scope) continue;
      const [, widthText, id, ref, range] = args;
      const name = ref.replace(/^\\/, "");
      const width = Number(widthText);
      if (readoutNames.includes(name) && !readouts.has(name)) {
        readouts.set(name, { value: "0", events: [] });
        readoutIds.set(id, name);
      }
      const limits = range?.match(/^\[(-?\d+)(?::(-?\d+))?\]$/);
      const left = limits ? Number(limits[1]) : width - 1;
      const right = limits ? Number(limits[2] ?? limits[1]) : 0;
      const bits = [];
      for (let i = 0; i < width; ++i) {
        const bit = left + Math.sign(right - left) * i;
        const key = width === 1 && !limits ? name : name + "[" + bit + "]";
        const index = netIndex.get(key);
        bits.push(index);
        if (index !== undefined && !traced.has(index)) traced.set(index, { value: 0, toggles: [] });
      }
      if (!byId.has(id)) byId.set(id, []);
      byId.get(id).push(bits);
    }
    continue;
  }
  if (line.startsWith("#")) {
    time = Number(line.slice(1));
    if (time > to) break;
    if (time > from) for (const net of traced.values()) net.last ??= net.value;
    continue;
  }
  if (!line || line.startsWith("$")) continue;
  const vector = /^[bB]([01xXzZ]+)\s+(\S+)$/.exec(line);
  const id = vector ? vector[2] : line.slice(1);
  const value = (vector ? vector[1] : line[0]).toLowerCase();
  const readout = readouts.get(readoutIds.get(id));
  if (readout) {
    const number = /^[01]+$/.test(value) ? parseInt(value, 2) : null;
    if (time <= from) readout.value = number;
    else readout.events.push([time - from, number]);
  }
  for (const bits of byId.get(id) || []) {
    const padded = value.padStart(bits.length, "0");
    bits.forEach((index, i) => { if (index !== undefined) apply(index, level(padded[i])); });
  }
}
lines.close();

// Propagate through buffer and inverter chains until no net changes.
const derived = new Map();
const valueOf = index => traced.get(index) ?? derived.get(index);
for (let changed = true; changed;) {
  changed = false;
  for (const [index, cell] of driver) {
    if (valueOf(index)) continue;
    const kind = passThrough(layout.cells[cell][1]);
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
const perTick = new Array(to - from + 1).fill(0);
for (const [, , list] of nets) for (const t of list) perTick[t]++;
const routed = layout.nets.filter(n => !n[1] && n[2].length).length;
const result = { format: "doom-cpu.film-activity.v1", design: layout.name, from, to, nets, clock, perTick,
  readouts: Object.fromEntries([...readouts].map(([name, r]) => [name, { initial: r.value, events: r.events }])) };
await writeFile(output, JSON.stringify(result));
console.log(`${nets.length}/${routed} routed signal nets animated (${traced.size} traced, ` +
  `${derived.size} through buffers), ${toggles} toggles in ticks ${from}-${to}`);
