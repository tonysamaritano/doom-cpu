// The shot API writes keys the film runtime accepts: cues sit between camera
// moves, flights mark their middle keys, and the resolved path passes through
// every mark smoothly.
import assert from "node:assert/strict";
import viewer from "../../tools/viewer/node.cjs";
import { Shot, mark, orbit } from "../../tools/film/director.mjs";

const at = (x, y, framing) => mark([x, y, 0], framing);
const shot = new Shot({ title: "t", time: [[0, 0], [12, 10]], trace: { from: 0, to: 10 } })
  .open(at(10, 10, { distance: 4, strip: 12 }))
  .move(orbit(at(10, 10, { distance: 6, strip: 0.36 }), 30), 3)
  .fly([at(40, 30, { distance: 80, strip: 12 }), at(100, 100, { distance: 900, strip: 1000 })], 7)
  .hold(2)
  .cue(1, { bloom: 1.4 });
const json = shot.toJSON();
const times = json.camera.map(k => k.t);
assert.deepEqual(times, [...times].sort((a, b) => a - b), "keys in time order");
assert.equal(json.camera.find(k => k.t === 1).bloom, 1.4);
assert.ok(!("pos" in json.camera.find(k => k.t === 1)), "a cue does not move the camera");
assert.equal(json.camera.filter(k => k.through).length, 1);
assert.throws(() => shot.cue(5, { distance: 3 }), /scene values/);
assert.throws(() => new Shot({ time: [[0, 0], [1, 1]] }).open(at(0, 0, { distance: 1 })).move(at(0, 0, { distance: 2 }), 0));

const path = viewer.camera.cameraPath(json.camera);
const motion = viewer.camera.pathMotion(path, json.duration, json.fps);
for (const name of ["zoom", "pan", "turn"]) assert.ok(motion[name].jolt < 0.2, name + " stays smooth");
for (const k of path.keys.filter(k => k.look)) {
  const { look } = path.at(k.t);
  assert.ok(Math.hypot(...look.map((v, i) => v - k.look[i])) < 1e-6 * k.distance + 1e-9, "passes mark at " + k.t);
}
// The etch follows the camera: half-way along the strip span it has moved.
const strip = path.scalar("strip", 2, undefined);
assert.ok(strip < 12 && strip > 0.36, "strip interpolates during the move");
