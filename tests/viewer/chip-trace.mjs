// Compare baked readouts with the mapped simulation. The column regression
// also checks every pixel written by the program, including consecutive reads.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readFileSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import viewer from "../../tools/viewer/node.cjs";
import { scanVcd } from "../../tools/activity/trace.mjs";
import { chipCorePrefix } from "../../tools/film/stages.mjs";

const [bundlePath, vcdPath, bakedPath, scope, kind = "sram"] = process.argv.slice(2);
const { def, libraries } = viewer.readBundle(bundlePath);
const layout = viewer.parseLayout(def, libraries, true);
const unescape = (name) => name.replace(/\\([\[\]])/g, "$1");
const ports = layout.pins
  .map(([name]) => unescape(name))
  .filter((name) => !/^V(DD|SS)(IO)?$/.test(name));
const banks = layout.cells
  .filter(([, master]) => /^fakeram/i.test(master))
  .map(([name]) => unescape(name));
assert.ok(banks.length >= 4);
const full = JSON.parse(readFileSync(bakedPath, "utf8"));
const prefix = chipCorePrefix(layout);
assert.ok(prefix, "Missing routed CPU signals");
const buses = {
  rom: ["rom_address", 12, 2],
  decode: [prefix + "d_pc", 32],
  execute: [prefix + "execute.pc", 32],
  memory: [prefix + "m_pc", 32],
  commit: [prefix + "commit.pc", 32],
  buffered: [prefix + "fetch.buffered", 2],
  stale: [prefix + "fetch.stale", 2],
  pending: [prefix + "fetch.pending", 2],
};
const members = ([name, width, low = 0]) =>
  Array.from({ length: width }, (_, i) => name + "[" + (i + low) + "]");
const scalars = ["fetch.accepted", "fetch.rsp_valid", "x_valid", "m_valid", "commit.valid"].map(
  (name) => prefix + name,
);
const wanted = new Set([...ports, ...scalars, ...Object.values(buses).flatMap(members)]);
const scopes = new Set([scope, ...banks.map((name) => `${scope}.${name}`)]);
const channels = new Map();
const key = (instance, pin) =>
  instance === scope ? pin : `${instance.slice(scope.length + 1)}:${pin}`;
await scanVcd(
  vcdPath,
  scopes,
  full.to,
  (channel) => {
    const { scope: instance, name } = channel;
    if (instance === scope ? !wanted.has(name) : !["ce_in", "we_in"].includes(name)) return false;
    channels.set(key(instance, name), channel.events);
    return true;
  },
  ({ events }, tick, value) => events.push([tick, parseInt(value, 2)]),
);
const bit = (name, tick) => {
  const value = channels.get(name)?.findLast(([at]) => at <= tick)?.[1];
  assert.ok(value === 0 || value === 1, "Missing binary trace for " + name);
  return value;
};
const bus = (spec, tick) =>
  members(spec).reduce((sum, name, i) => sum + bit(name, tick) * 2 ** (i + (spec[2] ?? 0)), 0);
const sample = (bake, name, tick) => {
  const readout = bake.readouts[name];
  assert.ok(readout, "Missing " + name);
  return readout.events.findLast(([at]) => at <= tick - bake.from)?.[1] ?? readout.initial;
};

function check(bake) {
  const expected = [];
  for (let tick = bake.from; tick <= bake.to; ++tick) {
    for (const name of ports)
      assert.equal(sample(bake, name, tick), bit(name, tick), name + " at tick " + tick);
    const enabled = banks.filter((name) => {
      const ce = bit(`${name}:ce_in`, tick);
      assert.equal(sample(bake, `ram_ce:${name}`, tick), ce, name + " CE at tick " + tick);
      return ce;
    });
    const write = enabled.some((name) => bit(`${name}:we_in`, tick));
    assert.equal(sample(bake, "sram_request", tick), Number(enabled.length > 0));
    assert.equal(sample(bake, "sram_write", tick), Number(write));
    assert.equal(
      sample(bake, "rom_byte_offset", tick),
      ports
        .filter((name) => name.startsWith("rom_address["))
        .reduce((sum, name) => sum + bit(name, tick) * 2 ** Number(name.match(/\[(\d+)\]$/)[1]), 0),
    );
    if (!bake.pipeline || tick === bake.from || !bit("clk", tick) || bit("clk", tick - 1)) continue;
    const before = tick - 1;
    const fresh =
      bus(buses.pending, before) > 0 &&
      bit(prefix + "fetch.rsp_valid", before) &&
      bus(buses.stale, before) === 0;
    const candidates = [
      [bit(prefix + "fetch.accepted", before), buses.rom],
      [bus(buses.buffered, before) > 0 || fresh, buses.decode],
      [bit(prefix + "x_valid", before), buses.execute],
      [bit(prefix + "m_valid", before), buses.memory],
      [bit(prefix + "commit.valid", before), buses.commit],
    ];
    expected.push([
      tick - bake.from,
      ...candidates.map(([valid, spec]) =>
        valid && !bit("reset", before) ? bus(spec, before) : -1,
      ),
    ]);
  }
  if (bake.pipeline) {
    assert.deepEqual(bake.pipeline, expected);
    assert.deepEqual(bake.pipelineLabels, [
      "Fetch accepted",
      "Decode candidate",
      "Execute",
      "Memory",
      "Commit",
    ]);
  }
  assert.deepEqual(bake.retirements, []);
}

check(full);
assert.equal(full.to, kind === "column" ? 639 : 79);
assert.ok(full.readouts.sram_request.events.some(([, value]) => value === 1));
assert.ok(full.readouts.sram_write.events.some(([, value]) => value === 1));
assert.ok(full.readouts.tx.events.some(([, value]) => value === 0));

if (kind === "column") {
  const pixels = [],
    texels = [];
  let lastPixelTick = 0;
  for (let tick = 1; tick <= full.to; ++tick) {
    if (!bit("clk", tick) || bit("clk", tick - 1)) continue;
    const before = tick - 1;
    if (sample(full, "pixel_write", before)) {
      assert.ok(sample(full, "texel_active", before));
      assert.ok(sample(full, "sram_write", before));
      pixels.push([sample(full, "pixel_address", before), sample(full, "pixel_data", before)]);
      lastPixelTick = tick;
    }
    if (sample(full, "texel_read", before)) texels.push(sample(full, "texel_data", before));
  }
  assert.deepEqual(
    texels,
    Array.from({ length: 16 }, (_, i) => i % 4),
  );
  assert.deepEqual(
    pixels,
    Array.from({ length: 16 }, (_, i) => [0x10001000 + i * 320, 0x22 + (i % 4) * 0x11]),
  );
  const firstTx = full.readouts.tx.events.find(([, value]) => value === 0)?.[0];
  assert.ok(firstTx > lastPixelTick, "UART must follow the last pixel's SRAM readback");
} else if (banks.length === 4) {
  const bakeScript = fileURLToPath(new URL("../../tools/film/bake.mjs", import.meta.url));
  const partialPath = join(dirname(bakedPath), "chip-trace-test-window-" + process.pid + ".json");
  const bake = (from, to) =>
    spawnSync(process.execPath, [bakeScript, bundlePath, vcdPath, partialPath, from, to, scope], {
      encoding: "utf8",
    });
  try {
    const partial = bake("13", "17");
    assert.equal(partial.status, 0, partial.stderr);
    const window = JSON.parse(readFileSync(partialPath, "utf8"));
    check(window);
    if (full.pipeline)
      assert.deepEqual(
        window.pipeline.map(([edge]) => edge),
        [2, 4],
      );
    assert.equal(window.readouts.clk.initial, 1);
    const noRising = bake("13", "14");
    assert.equal(noRising.status, 0, noRising.stderr);
    const short = JSON.parse(readFileSync(partialPath, "utf8"));
    assert.equal(short.pipeline, null);
    assert.equal(short.readouts.clk.initial, 1);
    assert.deepEqual(short.readouts.clk.events, [[1, 0]]);
    const outside = bake("77", "80");
    assert.notEqual(outside.status, 0);
    assert.match(outside.stderr, /window exceeds the captured VCD/);
  } finally {
    rmSync(partialPath, { force: true });
  }
}
console.log(
  `Verified ${ports.length} signal pads, ${banks.length} SRAM enables, and ${kind === "column" ? "sixteen texels and pixel writes" : "SRAM round trip"} through UART TX.`,
);
