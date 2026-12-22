"use strict";

// Exercise the same model as Die mode against a routed bundle and mapped bake.
// Usage: node tests/viewer/package.cjs viewer.zip activity.json
const assert = require("node:assert/strict");
const fs = require("node:fs");
const viewer = require("../../tools/viewer/node.cjs");
const [bundle, bake] = process.argv.slice(2);
const { def, libraries } = viewer.readBundle(bundle);
const layout = viewer.parseLayout(def, libraries, true);
const model = viewer.sceneModel(layout);
const data = viewer.packageDetail(model);
const { readouts } = JSON.parse(fs.readFileSync(bake, "utf8"));
assert.ok(model.package && model.package.margin > 0 && model.package.bottom < 0);
assert.equal(viewer.packageBounds({ die: layout.die, cells: [] }), null);
assert.equal(data.pads.length, layout.cells.filter((c) => c[1] === "RDIO45_BOND").length);
assert.equal(data.ram.length, layout.cells.filter((c) => /^fakeram/i.test(c[1])).length);
assert.ok(data.plate && data.art.length && data.metal.length && data.cells.length);
const ports = layout.pins
  .map(([name]) => name.replace(/\\([\[\]])/g, "$1"))
  .filter((name) => !/^V(DD|SS)(IO)?$/.test(name));
assert.deepEqual(data.readouts.filter((name) => !name.startsWith("ram_ce:")).sort(), ports.sort());
for (const name of data.readouts) assert.ok(readouts[name], "Missing waveform for " + name);
for (const bank of data.ram)
  assert.match(data.readouts[bank[5] - model.owners.ownedNets.length - 1], /^ram_ce:/);
for (const row of [...data.metal, ...data.cells, ...data.vias]) {
  const slot = row.at(-1);
  assert.ok(row.every(Number.isFinite) && slot >= 0 && slot <= model.owners.ownedNets.length);
}
if (readouts.pixel_write?.events.length) assert.ok(data.hasTexel);
console.log(data.width, "µm,", ports.length, "signal pads,", data.ram.length, "banks verified");
