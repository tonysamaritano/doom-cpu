// Bake routed-net activity for a die film from the gate-level capture.
//
// Every DEF signal net whose name appears in the VCD scope takes its traced
// value. Nets the router or clock-tree synthesis inserted after mapping have no
// VCD declaration; a net driven by a buffer or inverter inherits the value of
// that cell's input net, which covers the clock tree and repair buffers.
import { readFile, writeFile, rename, rm } from "node:fs/promises";
import { createHash, randomUUID } from "node:crypto";
import viewer from "../viewer/node.cjs";
const { readBundle, digest, parseLayout, netlistGraph, clockTreeDepth } = viewer;
import { scanVcd } from "../activity/trace.mjs";
import { STAGE_NAMES, chipCorePrefix, pipelineStages, pipelineOccupancy } from "./stages.mjs";

const [bundle, vcd, output, fromText, toText, scope = "TOP.risc_doom_core", receiptFile] =
  process.argv.slice(2);
if (!toText)
  throw Error(
    "Usage: node bake.mjs viewer.zip capture.vcd activity.json from-tick to-tick [scope] [capture-source.json]",
  );
const from = Number(fromText),
  to = Number(toText);
if (!Number.isSafeInteger(from) || !Number.isSafeInteger(to) || from < 0 || to <= from)
  throw Error("Expected an increasing tick window");

const sources = { bundle: await digest(bundle), vcd: await digest(vcd), scope };
if (receiptFile) {
  const receipt = JSON.parse(await readFile(receiptFile, "utf8"));
  const { bundle: capturedBundle, vcd: capturedVcd, ...capture } = receipt;
  if (capturedBundle !== sources.bundle || capturedVcd !== sources.vcd)
    throw Error("Capture provenance mismatch");
  sources.capture = capture;
}
const { def, libraries } = readBundle(bundle);
const hashText = (text) => createHash("sha256").update(text).digest("hex");
sources.geometry = { def: hashText(def), lefs: libraries.map(hashText).sort() };
const layout = parseLayout(def, libraries, true);
// Logical equivalences for Nangate45 post-mapping buffer insertion.
function bufferFunction(master) {
  if (/^(BUF|CLKBUF)_X\d+$/.test(master)) return "same";
  if (/^INV_X\d+$/.test(master)) return "invert";
  return null;
}

const chip = layout.name === "risc_doom_chip";
const graph = netlistGraph(layout, { packagePorts: chip });
const { netIndex, driver, inputs } = graph;
const traced = new Map();
const readoutNames = new Set([
  "clk",
  "reset",
  "retire_valid",
  "retire_pc",
  "wb_write",
  "wb_rd",
  "wb_data",
  "imem_req_addr",
  "imem_req_valid",
  "imem_req_ready",
  "imem_rsp_valid",
  "dmem_req_addr",
  "dmem_req_valid",
  "dmem_req_ready",
  "dmem_rsp_valid",
]);
const unescapeBrackets = (name) => name.replace(/\\([\[\]])/g, "$1");
if (chip) for (const [name] of layout.pins) readoutNames.add(unescapeBrackets(name));
const readouts = new Map();
const live = {};
const retirements = [];
let prior,
  sampleTick = -1;
const { end } = await scanVcd(
  vcd,
  scope,
  to,
  (channel) => {
    const { name, width, keys, left, right } = channel;
    if (readoutNames.has(name)) readouts.set(name, { initial: null, events: [] });
    channel.bits = Array.from({ length: width }, (_, i) => {
      const key =
        keys?.[i] ?? (width === 1 ? name : name + "[" + (left + Math.sign(right - left) * i) + "]");
      const index = netIndex.get(key);
      if (index !== undefined && !traced.has(index))
        traced.set(index, { value: null, last: null, toggles: [] });
      return index;
    });
    return readouts.has(name) || channel.bits.some((i) => i !== undefined);
  },
  (channel, time, value) => {
    if (sampleTick !== time) {
      prior = { ...live };
      sampleTick = time;
    }
    const r = readouts.get(channel.name);
    if (r) {
      if (/[xz]/.test(value))
        throw Error("Unknown film readout " + channel.name + " at tick " + time);
      const number = parseInt(value, 2);
      live[channel.name] = number;
      if (time <= from) r.initial = number;
      else r.events.push([time - from, number]);
      // The core harness checks retirement before the rising edge. Capture all
      // simultaneous fields from the preceding sample, including consecutive commits.
      if (
        channel.name === "clk" &&
        prior.clk === 0 &&
        number === 1 &&
        prior.retire_valid &&
        !prior.reset
      ) {
        if (time <= from) retirements.length = 0;
        retirements.push({
          at: time - from,
          pc: prior.retire_pc,
          write: prior.wb_write,
          rd: prior.wb_rd,
          data: prior.wb_data,
        });
      }
    }
    channel.bits.forEach((index, i) => {
      if (index === undefined) return;
      const n = traced.get(index);
      const bit = value[i];
      if (bit !== "0" && bit !== "1")
        throw Error("Binary film requires a known value for " + channel.name + " at tick " + time);
      const next = Number(bit);
      if (time <= from) n.value = next;
      else if (n.last !== next) n.toggles.push(time);
      n.last = next;
    });
  },
);
if (end < to) throw Error("Film window exceeds the captured VCD");
if (!traced.size) throw Error("No mapped signals in VCD scope " + scope);
for (const n of traced.values())
  if (n.value === null) throw Error("Missing initial net value in film window");

// Propagate through buffer and inverter chains until no net changes.
const derived = new Map();
const valueOf = (index) => traced.get(index) ?? derived.get(index);
for (let changed = true; changed;) {
  changed = false;
  for (const [index, cell] of driver) {
    if (valueOf(index)) continue;
    const kind = bufferFunction(layout.cells[cell][1]);
    const source = kind && inputs.get(cell)?.length === 1 && valueOf(inputs.get(cell)[0][0]);
    if (!source) continue;
    derived.set(index, {
      value: kind === "invert" ? 1 - source.value : source.value,
      toggles: source.toggles,
      derived: true,
    });
    changed = true;
  }
}

const nets = [];
const clock = [];
const chipClock = chip && clockTreeDepth(layout, graph).nets;
let toggles = 0;
for (const [index, net] of [...traced, ...derived].sort((a, b) => a[0] - b[0])) {
  if (!layout.nets[index][2].length) continue;
  nets.push([index, net.value, net.toggles.map((t) => t - from), driver.get(index) ?? -1]);
  toggles += net.toggles.length;
  if (chipClock ? chipClock.has(index) : /^clk$|clknet_/.test(layout.nets[index][0]))
    clock.push(index);
}
// Build complete readouts from flattened bit nets. The ROM port exports
// byte-offset bits [13:2]; its two omitted low bits are zero by interface.
function packReadout(
  indices,
  scale = 1,
  combine = (values) => values.reduce((sum, bit, i) => sum + bit * 2 ** i, 0),
) {
  const members = indices.map(valueOf);
  if (!members.length || members.some((n) => !n)) return null;
  const values = members.map((n) => n.value);
  const initial = combine(values) * scale,
    changes = new Map();
  members.forEach((n, i) => {
    for (const tick of n.toggles) {
      if (!changes.has(tick)) changes.set(tick, []);
      changes.get(tick).push(i);
    }
  });
  const events = [];
  let prior = initial;
  for (const [at, flips] of [...changes].sort(([a], [b]) => a - b)) {
    for (const i of flips) values[i] ^= 1;
    const value = combine(values) * scale;
    if (value !== prior) {
      events.push([at - from, value]);
      prior = value;
    }
  }
  return { initial, events };
}
function routedValue(routed, width = 1, low = 0, scale = 2 ** low) {
  const indices =
    width === 1
      ? [netIndex.get(routed)]
      : Array.from({ length: width }, (_, i) => netIndex.get(routed + "[" + (i + low) + "]"));
  return packReadout(indices, scale);
}
function routedReadout(name, routed, width = 1, low = 0) {
  const readout = routedValue(routed, width, low);
  if (readout) readouts.set(name, readout);
  return readout;
}
// Apply combinational logic after every operand has taken its value at a tick.
function combineReadouts(members, combine) {
  if (members.some((member) => !member || member.initial === null)) return null;
  const values = members.map((member) => member.initial);
  const initial = combine(values);
  const changes = members.flatMap((member, i) =>
    member.events.map(([at, value]) => [at, i, value]),
  );
  changes.sort(([a], [b]) => a - b);
  const events = [];
  let previous = initial;
  for (let i = 0; i < changes.length;) {
    const at = changes[i][0];
    do {
      const [, member, value] = changes[i++];
      values[member] = value;
    } while (changes[i]?.[0] === at);
    const value = combine(values);
    if (value !== previous) events.push([at, value]);
    previous = value;
  }
  return { initial, events };
}
function tp1Readouts(bankCount) {
  const active = [...netIndex.keys()].find((name) => name.endsWith(".with_tp1.tp1.pixels.active"));
  if (!active) return;
  const pixels = active.slice(0, -"active".length);
  const sram = "soc.with_sram0.";
  const put = (name, members, combine) => {
    const readout = combineReadouts(members, combine);
    if (readout) readouts.set(name, readout);
    return readout;
  };
  routedReadout("texel_active", active);
  // Requester 2 is TP1. Only its accepted stores write pixels. The pixel
  // engine supplies the byte address and the arbiter carries the masked data.
  const write = put(
    "pixel_write",
    [routedValue(sram + "arbiter.accepted[2]"), routedValue(sram + "arbiter.ram_req_write")],
    ([accepted, store]) => accepted & store,
  );
  const lane = routedValue(pixels + "pixel_shift", 2, 3);
  put(
    "pixel_address",
    [routedValue(pixels + "write_dest", 30, 2), lane],
    ([word, shift]) => word + (shift >> 3),
  );
  put(
    "pixel_data",
    [write, lane, routedValue(sram + "arbiter.ram_req_data", 32)],
    ([valid, shift, word]) => (valid ? (word >>> shift) & 0xff : 0),
  );
  // SRAM replies carry the engine's saved request owner and byte lane.
  // SRAM_TEXEL is owner 1; owner 2 is a colormap fill.
  const returned = put("texel_read", [routedValue(pixels + "reply_owner", 2)], ([owner]) =>
    Number(owner === 1),
  );
  const data = Array.from({ length: bankCount }, (_, i) =>
    routedValue(sram + "ram.banks_out", 32, 32 * i, 1),
  );
  if (bankCount) {
    const bank =
      bankCount === 1
        ? { initial: 0, events: [] }
        : routedValue(sram + "ram.read_bank", Math.log2(bankCount));
    put(
      "texel_data",
      [returned, routedValue(pixels + "reply_lane", 2), bank, ...data],
      ([valid, byte, bankIndex, ...words]) =>
        valid ? (words[bankIndex] >>> (8 * byte)) & 0xff : 0,
    );
  }
}
if (chip) {
  const core = chipCorePrefix(layout);
  routedReadout("fetch_accepted", core + "fetch.accepted");
  routedReadout("imem_rsp_valid", core + "fetch.rsp_valid");
  const romPins = Array.from({ length: 21 }, (_, i) => readouts.get(`rom_address[${i + 2}]`));
  const rom = combineReadouts(romPins, (bits) =>
    bits.reduce((sum, bit, i) => sum + bit * 2 ** (i + 2), 0),
  );
  if (rom) readouts.set("rom_byte_offset", rom);
  else routedReadout("rom_byte_offset", "rom_address", 12, 2);
  routedReadout("commit_valid", core + "commit.valid");
  routedReadout("commit_pc", core + "commit.pc", 32);
  // The generic data-port handshake has been optimized away. Each SRAM bank
  // retains an active-high chip enable, so these are observed SRAM requests.
  const banks = [];
  let dataBanks = 0;
  for (const [cell, inputs] of graph.inputs)
    if (/^fakeram/i.test(layout.cells[cell][1])) {
      const pins = new Map(inputs.map(([index, pin]) => [pin, index]));
      const instance = unescapeBrackets(layout.cells[cell][0]);
      const enable = pins.get("ce_in");
      const readout = packReadout([enable]);
      if (readout) readouts.set("ram_ce:" + instance, readout);
      banks.push([enable, pins.get("we_in")]);
      if (instance.startsWith("soc.with_sram0.ram.bank_macro[")) dataBanks++;
    }
  const enables = [...new Set(banks.map(([enable]) => enable))];
  const sram = packReadout(enables, 1, (values) => Number(values.includes(1)));
  if (sram) readouts.set("sram_request", sram);
  const writes = packReadout(banks.flat(), 1, (values) =>
    Number(banks.some((_, i) => values[i * 2] && values[i * 2 + 1])),
  );
  if (writes) readouts.set("sram_write", writes);
  for (const [display, net, width] of [
    ["decode_pc", "d_pc", 32],
    ["execute_valid", "x_valid", 1],
    ["execute_pc", "execute.pc", 32],
    ["memory_valid", "m_valid", 1],
    ["memory_pc", "m_pc", 32],
    ["fetch_buffered", "fetch.buffered", 2],
    ["fetch_pending", "fetch.pending", 2],
    ["fetch_stale", "fetch.stale", 2],
  ])
    routedReadout(display, core + net, width);
  tp1Readouts(dataBanks);
}

// Existing core films retain their historical occupancy reconstruction.
// The chip uses the stage state, fetch queue and handshakes that survive mapping.
const valueAt = (index, tick) => {
  const n = traced.get(index);
  if (!n) return undefined;
  let flips = 0;
  for (const t of n.toggles) {
    if (t > tick) break;
    flips++;
  }
  return n.value ^ (flips & 1);
};
const clk = readouts.get("clk");
const edges = clk ? clk.events.filter(([, v]) => v === 1).map(([t]) => t + from) : [];
const readAt = (name, tick) => {
  const r = readouts.get(name);
  const event = r?.events.findLast(([at]) => at <= tick - from);
  return event?.[1] ?? r?.initial;
};
function chipOccupancy() {
  const names = [
    "reset",
    "fetch_accepted",
    "rom_byte_offset",
    "fetch_buffered",
    "fetch_pending",
    "fetch_stale",
    "imem_rsp_valid",
    "decode_pc",
    "execute_valid",
    "execute_pc",
    "memory_valid",
    "memory_pc",
    "commit_valid",
    "commit_pc",
  ];
  if (!edges.length || names.some((name) => readouts.get(name)?.initial == null)) return null;
  return edges.map((edge) => {
    // Values at the preceding tick are those presented to this rising edge.
    const get = (name) => readAt(name, edge - 1);
    if (get("reset")) return [edge - from, -1, -1, -1, -1, -1];
    const fresh = get("fetch_pending") && get("imem_rsp_valid") && !get("fetch_stale");
    const buffered = get("fetch_buffered");
    // These are candidates visible at the fetch/decode interface. Redirect
    // qualification and decode consumption do not survive flattening.
    return [
      edge - from,
      get("fetch_accepted") ? get("rom_byte_offset") : -1,
      buffered || fresh ? get("decode_pc") : -1,
      get("execute_valid") ? get("execute_pc") : -1,
      get("memory_valid") ? get("memory_pc") : -1,
      get("commit_valid") ? get("commit_pc") : -1,
    ];
  });
}
const stages = pipelineStages(layout, graph);
const pipeline = chip
  ? chipOccupancy()
  : (pipelineOccupancy((name, tick) => valueAt(netIndex.get(name), tick), edges)?.map(
      ([edge, ...slots]) => [edge - from, ...slots],
    ) ?? null);
const pipelineLabels = chip
  ? ["Fetch accepted", "Decode candidate", "Execute", "Memory", "Commit"]
  : undefined;

const routed = layout.nets.filter((n) => !n[1] && n[2].length).length;
const result = {
  format: "doom-cpu.film-activity.v3",
  sources,
  retirements,
  design: layout.name,
  from,
  to,
  nets,
  clock,
  readouts: Object.fromEntries(readouts),
  stages: {
    names: STAGE_NAMES,
    cells: [...stages.cells],
    nets: [...stages.nets],
    counts: stages.counts,
  },
  pipeline,
  pipelineLabels,
};
const temp = output + "." + randomUUID() + ".tmp";
try {
  await writeFile(temp, JSON.stringify(result));
  await rename(temp, output);
} finally {
  await rm(temp, { force: true });
}
console.log(
  `${nets.length}/${routed} routed signal nets animated (${traced.size} traced, ` +
    `${derived.size} through buffers), ${toggles} toggles in ticks ${from}-${to}`,
);
console.log(
  "Pipeline stages: " +
    Object.entries(stages.counts)
      .map(([k, v]) => k + " " + v)
      .join(", ") +
    (stages.unclassified.length
      ? "; unclassified registers: " + stages.unclassified.slice(0, 8).join(" ")
      : "") +
    (pipeline
      ? "; " + pipeline.length + " cycles of stage occupancy"
      : "; no stage occupancy readouts"),
);
