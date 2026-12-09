// Compare chip viewer values with the mapped simulation, independently of the
// bake's regrouping of scalar VCD channels. Run from rd32imd-tp1-chip-activity.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readFileSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import viewer from "../../tools/viewer/node.cjs";
import { readTrace } from "../../tools/activity/trace.mjs";

const [bundlePath, vcdPath, bakedPath, scope] = process.argv.slice(2);
const { def, libraries } = viewer.readBundle(bundlePath);
const layout = viewer.parseLayout(def, libraries, true);
const graph = viewer.netlistGraph(layout);
const macroBanks = [...graph.inputs].filter(([cell]) => /^fakeram/i.test(layout.cells[cell][1]));
const wireName = index => layout.nets[index][0].replace(/\\([\[\]])/g, "$1");
const banks = macroBanks.map(([, pins]) => {
  const at = pin => pins.find(([, name]) => name === pin)[0];
  // The mapped Verilog connects the bank write pins to a common request.
  // Routing may insert a same-polarity buffer in front of one of these pins.
  return wireName(at("ce_in"));
});
assert.equal(banks.length, 4);
const commonWrite = "soc.with_sram0.arbiter.ram_req_write";
const prefix = "soc.core.";
const scalars = ["clk", "reset", "tx", prefix + "fetch.accepted", prefix + "fetch.rsp_valid",
  prefix + "x_valid", prefix + "m_valid", prefix + "commit.valid", commonWrite, ...banks];
const buses = [
  ["rom_address", 12, 2], [prefix + "d_pc", 32, 0], [prefix + "execute.pc", 32, 0],
  [prefix + "m_pc", 32, 0], [prefix + "commit.pc", 32, 0], [prefix + "fetch.buffered", 2, 0],
  [prefix + "fetch.stale", 2, 0], [prefix + "fetch.pending", 2, 0]
];
const members = (name, width, low) => Array.from({ length: width }, (_, i) => name + "[" + (i + low) + "]");
const names = new Set([...scalars, ...buses.flatMap(bus => members(...bus))]);
const full = JSON.parse(readFileSync(bakedPath, "utf8"));
const { channels } = await readTrace(vcdPath, scope, names, full.to);
const bit = (name, tick) => Number(channels.get(name).events.findLast(([at]) => at <= tick)?.[1]);
const bus = ([name, width, low], tick) =>
  members(name, width, low).reduce((sum, member, i) => sum + bit(member, tick) * 2 ** (i + low), 0);

function check(bake) {
  const sample = (name, tick) => {
    const readout = bake.readouts[name];
    assert.ok(readout, "Missing " + name);
    return readout.events.findLast(([at]) => at <= tick - bake.from)?.[1] ?? readout.initial;
  };
  const expected = [];
  for (let t = bake.from; t <= bake.to; ++t) {
    const accept = bit(prefix + "fetch.accepted", t);
    const sram = Number(banks.some(name => bit(name, t)));
    const write = Number(sram && bit(commonWrite, t));
    for (const [name, value] of [
      ["clk", bit("clk", t)], ["reset", bit("reset", t)], ["tx", bit("tx", t)],
      ["fetch_accepted", accept], ["rom_byte_offset", bus(buses[0], t)],
      ["sram_request", sram], ["sram_write", write],
      ["commit_valid", bit(prefix + "commit.valid", t)], ["commit_pc", bus(buses[4], t)]
    ]) assert.equal(sample(name, t), value, name + " at physical tick " + t);
    if (t === bake.from || !bit("clk", t) || bit("clk", t - 1)) continue;
    const before = t - 1;
    const fresh = bus(buses[7], before) > 0 && bit(prefix + "fetch.rsp_valid", before) &&
      bus(buses[6], before) === 0;
    const candidates = [
      [bit(prefix + "fetch.accepted", before), buses[0]],
      [bus(buses[5], before) > 0 || fresh, buses[1]],
      [bit(prefix + "x_valid", before), buses[2]],
      [bit(prefix + "m_valid", before), buses[3]],
      [bit(prefix + "commit.valid", before), buses[4]]
    ];
    expected.push([t - bake.from,
      ...candidates.map(([valid, bits]) => valid && !bit("reset", before) ? bus(bits, before) : -1)]);
  }
  assert.deepEqual(bake.pipeline, expected);
  assert.deepEqual(bake.pipelineLabels, ["Fetch accepted", "Decode candidate", "Execute", "Memory", "Commit"]);
  assert.deepEqual(bake.retirements, []);
}
check(full);
assert.equal(full.pipeline.length, 40);
const first = full.pipeline.find(([, fetched]) => fetched >= 0);
assert.deepEqual(first?.slice(0, 2), [5, 0]);
assert.ok(full.readouts.sram_request.events.some(([, v]) => v === 1));
assert.ok(full.readouts.sram_write.events.some(([, v]) => v === 1));
assert.ok(full.readouts.tx.events.some(([, v]) => v === 0));

const bakeScript = fileURLToPath(new URL("../../tools/film/bake.mjs", import.meta.url));
const partialPath = join(dirname(bakedPath), "chip-trace-test-window-" + process.pid + ".json");
try {
  const partial = spawnSync(process.execPath, [bakeScript, bundlePath, vcdPath, partialPath, "13", "17", scope],
    { encoding: "utf8" });
  assert.equal(partial.status, 0, partial.stderr);
  const window = JSON.parse(readFileSync(partialPath, "utf8"));
  check(window);
  assert.deepEqual(window.pipeline.map(([edge]) => edge), [2, 4]);
  assert.equal(window.readouts.clk.initial, 1);
  const noRising = spawnSync(process.execPath, [bakeScript, bundlePath, vcdPath, partialPath, "13", "14", scope],
    { encoding: "utf8" });
  assert.equal(noRising.status, 0, noRising.stderr);
  const short = JSON.parse(readFileSync(partialPath, "utf8"));
  assert.equal(short.pipeline, null);
  assert.equal(short.readouts.clk.initial, 1);
  assert.deepEqual(short.readouts.clk.events, [[1, 0]]);
  const outside = spawnSync(process.execPath, [bakeScript, bundlePath, vcdPath, partialPath, "77", "80", scope],
    { encoding: "utf8" });
  assert.notEqual(outside.status, 0);
  assert.match(outside.stderr, /window exceeds the captured VCD/);
} finally {
  rmSync(partialPath, { force: true });
}
console.log("Verified 40 mapped cycles, SRAM read/write and UART, with same-tick and clipped-window checks.");
