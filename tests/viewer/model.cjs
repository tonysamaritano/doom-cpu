"use strict";

// The viewer's model layer in Node: the bundle reader (both the browser path
// and the Node path), the layer table and world mapping, and the per-pass
// specs every mode draws from.
const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const { mkdtempSync, writeFileSync, readFileSync, rmSync } = require("node:fs");
const { tmpdir } = require("node:os");
const { join } = require("node:path");
const viewer = require("../../tools/viewer/node.cjs");

// The frame loop keeps at most one frame queued, even when an animation step
// asks for a redraw (the camera transition does on every frame).
{
  const queue = [];
  globalThis.requestAnimationFrame = (callback) => queue.push(callback);
  let draws = 0,
    frames = 0;
  const loop = frameLoop(() => ++draws);
  loop.animate(() => {
    loop.redraw();
    return ++frames < 5;
  });
  for (let t = 0; queue.length; ++t) {
    assert.equal(queue.length, 1, "one queued frame");
    queue.shift()(t);
  }
  assert.equal(frames, 5);
  assert.equal(draws, 5);
  delete globalThis.requestAnimationFrame;
}

// Camera paths across scales: a pure zoom spends equal time on each factor
// of ten, a flight keeps its speed through every mark, and the review sees
// both as smooth.
{
  const { cameraPath, pathMotion, poseEye } = viewer.camera;
  const key = (t, look, distance, extra = {}) => ({
    t,
    look,
    distance,
    azimuth: 0,
    elevation: 40,
    pos: poseEye({ look, distance, azimuth: 0, elevation: 40 }),
    ...extra,
  });
  const distanceAt = (path, t) => {
    const { eye, look } = path.at(t);
    return Math.hypot(...eye.map((v, i) => v - look[i]));
  };
  const zoom = cameraPath([
    key(0, [0, 0, 0], 2, { flight: true, ramp: 0.001 }),
    key(3, [0, 0, 0], 2000),
  ]);
  for (const [t, d] of [
    [1, 20],
    [2, 200],
  ])
    assert.ok(Math.abs(distanceAt(zoom, t) / d - 1) < 0.02, "log zoom at " + t);
  const flight = cameraPath([
    key(0, [0, 0, 0], 3),
    key(4, [40, 0, 0], 80, { through: true }),
    key(6, [120, 60, 0], 400, { through: true }),
    key(10, [200, 200, 0], 1600),
  ]);
  const times = flight.keys.map((k) => k.t);
  assert.deepEqual([times[0], times.at(-1)], [0, 10]);
  assert.ok(
    times.every((t, i) => !i || t > times[i - 1]),
    "through keys stay in order",
  );
  for (const [i, k] of flight.keys.entries()) {
    const { look } = flight.at(k.t);
    assert.ok(
      Math.hypot(...look.map((v, j) => v - k.look[j])) < 1e-6 * k.distance + 1e-9,
      "passes mark " + i,
    );
  }
  const motion = pathMotion(flight, 10, 30);
  for (const name of ["zoom", "pan", "turn"])
    assert.ok(motion[name].jolt < 0.2, name + " stays smooth");
  // A literal span between unanchored keys keeps the Catmull-Rom path.
  const raw = cameraPath([
    { t: 0, pos: [0, -10, 10], look: [0, 0, 0] },
    { t: 1, pos: [10, -10, 10], look: [10, 0, 0] },
  ]);
  assert.deepEqual(
    raw.at(0.5).look.map((v) => +v.toFixed(6)),
    [5, 0, 0],
  );
}

// Film shots validate subsystem callouts and mode dissolves.
{
  const bake = {
    format: "doom-cpu.film-activity.v3",
    from: 0,
    to: 10,
    retirements: [],
    readouts: {},
  };
  const base = {
    width: 64,
    height: 36,
    fps: 10,
    duration: 1,
    trace: { from: 0, to: 10 },
    time: [
      [0, 0],
      [1, 10],
    ],
    camera: [{ t: 0, pos: [0, -10, 10], look: [0, 0, 0] }],
  };
  const resolve = (extra) => viewer.resolveFilmShot({}, { ...base, ...extra }, bake);
  resolve({ labels: [{ from: 0, to: 1, text: "Fetch", groups: ["fetch"] }] });
  resolve({ labels: [{ from: 0, to: 1, text: "Fetch", groups: ["fetch"], color: "subsystem" }] });
  resolve({ labels: [{ from: 0, to: 1, text: "Fetch", groups: ["fetch"], color: [1, 0.5, 0] }] });
  assert.throws(
    () =>
      resolve({ labels: [{ from: 0, to: 1, text: "Fetch", groups: ["fetch"], color: [2, 0, 0] }] }),
    /Callout color/,
  );
  assert.throws(
    () => resolve({ labels: [{ from: 0, to: 1, text: "X", groups: ["nope"] }] }),
    /Unknown subsystem/,
  );
  assert.throws(() => resolve({ camera: [...base.camera, { t: 0.5, dissolve: 1 }] }), /dissolve/);
  assert.throws(
    () => resolve({ labels: [{ from: 0, to: 1, text: "IF", stage: 0 }] }),
    /pipeline occupancy/,
  );
  resolve({ camera: [{ ...base.camera[0], screen: -0.4 }] });
  assert.throws(() => resolve({ camera: [{ ...base.camera[0], screen: 1.5 }] }), /screen/);
}

const tech = `LAYER m1
 TYPE ROUTING ;
 WIDTH 0.1 ;
 HEIGHT 0.4 ;
 THICKNESS 0.2 ;
END m1
LAYER v1
 TYPE CUT ;
 WIDTH 0.07 ;
END v1
LAYER m2
 TYPE ROUTING ;
 WIDTH 0.14 ;
 HEIGHT 1 ;
 THICKNESS 0.3 ;
END m2
VIA V12 DEFAULT
 LAYER m1 ;
 LAYER v1 ;
 LAYER m2 ;
END V12
`;
const cells = `MACRO INV_X1
 CLASS CORE ;
 SIZE 1 BY 1.4 ;
 PIN Z
  DIRECTION OUTPUT ;
  PORT
   LAYER m1 ;
   RECT 0.1 0.2 0.3 1.2 ;
  END
 END Z
END INV_X1
MACRO PAD_IO
 CLASS PAD ;
 SIZE 20 BY 40 ;
 OBS
   LAYER m2 ;
   RECT 0 0 20 40 ;
 END
END PAD_IO
`;
const def = `DESIGN demo ;
UNITS DISTANCE MICRONS 1000 ;
DIEAREA ( 0 0 ) ( 100000 60000 ) ;
COMPONENTS 2 ;
- u0 INV_X1 + PLACED ( 10000 20000 ) N ;
- pad_tx PAD_IO + FIXED ( 0 0 ) N ;
END COMPONENTS
PINS 1 ;
- tx + NET tx + DIRECTION OUTPUT + LAYER m2 ( 0 0 ) ( 100 100 ) + PLACED ( 50000 0 ) N ;
END PINS
NETS 1 ;
- tx ( u0 Z ) + ROUTED m1 ( 10000 20000 ) ( 30000 * ) V12 ( * 50000 ) ;
END NETS
SPECIALNETS 1 ;
- VDD + ROUTED m2 200 + SHAPE STRIPE ( 0 1000 ) ( 100000 1000 ) ;
END SPECIALNETS
END DESIGN
`;

(async () => {
  const root = mkdtempSync(join(tmpdir(), "viewer-model-"));
  try {
    // Bundles: CMake writes deflated entries; a stored archive must read too.
    for (const [file, text] of Object.entries({
      "demo.def": def,
      "tech.lef": tech,
      "cells.lef": cells,
    }))
      writeFileSync(join(root, file), text);
    execFileSync(
      process.argv[2] || "cmake",
      ["-E", "tar", "cf", "bundle.zip", "--format=zip", "--", "demo.def", "tech.lef", "cells.lef"],
      { cwd: root },
    );
    const node = viewer.readBundle(join(root, "bundle.zip"));
    assert.equal(node.def, def);
    assert.deepEqual(node.libraries, [tech, cells]);
    assert.deepEqual(node.names, ["demo.def", "tech.lef", "cells.lef"]);
    // Small reads share Node's buffer pool: hand over only this file's bytes.
    const zip = readFileSync(join(root, "bundle.zip"));
    const browser = await viewer.openBundle(
      zip.buffer.slice(zip.byteOffset, zip.byteOffset + zip.byteLength),
    );
    assert.equal(browser.def, def);
    assert.deepEqual(browser.libraries, [tech, cells]);
    writeFileSync(join(root, "stored.zip"), storedZip({ "demo.def": def, "tech.lef": tech }));
    assert.deepEqual(viewer.readBundle(join(root, "stored.zip")).libraries, [tech]);
    assert.throws(() => viewer.bundleFiles(["a.def", "b.def", "t.lef"]), /one DEF/);
    assert.throws(() => viewer.bundleFiles(["a.def"]), /one DEF/);
    assert.throws(() => viewer.bundleFiles(["../a.def", "t.lef"]), /Unsupported bundle entry/);
    assert.throws(() => viewer.zipEntries(new Uint8Array(64)), /Not a ZIP/);

    // Layout seams for pads, macros and art.
    const layout = viewer.parseLayout(def, [tech, cells]);
    assert.equal(layout.macroClass.get("PAD_IO"), "PAD");
    assert.equal(layout.macroClass.get("INV_X1"), "CORE");
    assert.deepEqual(JSON.parse(JSON.stringify(layout.obstructions.get("PAD_IO"))), [
      { layer: "m2", coords: [0, 0, 20, 40] },
    ]);
    assert.deepEqual(layout.cuts, [null, 0.07]);

    const manifest = viewer.layoutAnchors(layout);
    assert.deepEqual(manifest["pad:tx"], [0, 0, 20, 40]);
    assert.deepEqual(manifest["pin:tx"], [50, 0, 50, 0]);
    assert.deepEqual(viewer.layoutAnchor(layout, "cell:u0", manifest), [10, 20, 11, 21.4]);
    const shot = {
      trace: { from: 0, to: 2 },
      width: 200,
      height: 100,
      fps: 30,
      duration: 1,
      time: [[0, 0]],
      camera: [{ t: 0, anchor: "pad:tx", distance: 100, elevation: 90 }],
    };
    const bake = { ...shot.trace, format: "doom-cpu.film-activity.v3" };
    const [pose] = viewer.resolveFilmShot({}, shot, bake, layout).camera;
    assert.deepEqual(pose.look, [10, 20, 0]);
    assert.ok(Math.abs(pose.pos[1] - 20) < 1e-8 && pose.pos[2] === 100);
    shot.camera[0].anchor = "pad:missing";
    assert.throws(() => viewer.resolveFilmShot({}, shot, bake, layout), /Unknown camera anchor/);

    // One layer table: world mapping, height exaggeration and slabs.
    const stack = viewer.layerStack(layout);
    assert.equal(stack.centerX, 50);
    assert.equal(stack.centerY, 30);
    assert.equal(stack.H1, 0.4);
    assert.equal(stack.top, 1.3);
    assert.deepEqual(stack.world(10, 20, 3), [-40, 3, 10]);
    assert.deepEqual(stack.layoutPoint(stack.world(12.5, 7.25, 0.25)), [12.5, 7.25, 0.25]);
    assert.equal(stack.liftY(0.3, 4), 0.3);
    assert.ok(Math.abs(stack.liftY(1, 4) - (0.4 + 0.6 * 4)) < 1e-12);
    // A layer's mid-plane is lifted; its thickness is not.
    assert.deepEqual(stack.slab(1, 1), { centre: 0.5, thickness: 0.2 });
    assert.ok(Math.abs(stack.slab(1, 4).centre - (0.4 + 0.1 * 4)) < 1e-12);
    const m2 = stack.slab(2, 3, 2);
    assert.ok(Math.abs(m2.centre - (0.4 + (1.15 - 0.4) * 3)) < 1e-12);
    assert.equal(m2.thickness, 0.6);
    assert.equal(stack.layers[1].cut, 0.07);
    assert.equal(stack.layers[2].cut, 0.07);
    assert.notEqual(stack.layers[1].color, stack.layers[2].color);

    // Specs: one routed signal net owns texel 0; power has no owner.
    const owners = viewer.sceneOwners(layout);
    assert.deepEqual(owners.ownedNets, [0]);
    const { lines, vias } = viewer.wireSpecs(layout, stack, owners);
    const { KIND } = viewer;
    assert.deepEqual(lines[0], [20 - 50, 30 - 20, 20.1, 0.1, 0.5, 0.2, 0, 1, KIND.signal]);
    assert.deepEqual(lines[1].slice(0, 2), [30 - 50, 30 - 35]);
    assert.deepEqual(lines[1].slice(6), [0, 2, KIND.signal]);
    assert.deepEqual(lines[2].slice(2), [100.2, 0.2, 1.15, 0.3, -1, 2, KIND.power]);
    assert.deepEqual(vias, [[30 - 50, 30 - 20, 0.07, 0, 0.5, 0.2, 1.15, 0.3, 1, KIND.via]]);
    const cellSpecs = viewer.cellSpecs(layout, stack);
    assert.equal(cellSpecs.footprints.length, 2);
    assert.deepEqual(cellSpecs.cellLines[0].slice(6), [0, 1, KIND.cellMetal]);
    assert.deepEqual(viewer.pinSpecs(layout, stack)[0].slice(6), [-1, 2, KIND.pin]);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
})().catch((error) => {
  console.error(error);
  process.exit(1);
});

// A minimal stored (uncompressed) ZIP, with CRCs left zero: the reader takes
// sizes from the central directory and does not check CRCs.
function storedZip(files) {
  const locals = [],
    centrals = [];
  let offset = 0;
  for (const [name, text] of Object.entries(files)) {
    const data = Buffer.from(text),
      nameBytes = Buffer.from(name);
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt32LE(data.length, 18);
    local.writeUInt32LE(data.length, 22);
    local.writeUInt16LE(nameBytes.length, 26);
    const central = Buffer.alloc(46);
    central.writeUInt32LE(0x02014b50, 0);
    central.writeUInt32LE(data.length, 20);
    central.writeUInt32LE(data.length, 24);
    central.writeUInt16LE(nameBytes.length, 28);
    central.writeUInt32LE(offset, 42);
    locals.push(local, nameBytes, data);
    centrals.push(central, nameBytes);
    offset += 30 + nameBytes.length + data.length;
  }
  const directory = Buffer.concat(centrals),
    end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0);
  end.writeUInt16LE(Object.keys(files).length, 8);
  end.writeUInt16LE(Object.keys(files).length, 10);
  end.writeUInt32LE(directory.length, 12);
  end.writeUInt32LE(offset, 16);
  return Buffer.concat([...locals, directory, end]);
}
