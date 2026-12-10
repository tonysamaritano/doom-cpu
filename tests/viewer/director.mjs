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

// Carried scene values hold through moves, give way to cues, and step values
// (mode) apply once.
{
  const s = new Shot({ time: [[0, 0], [10, 10]], trace: { from: 0, to: 10 } })
    .open(at(0, 0, { distance: 50, mode: "die", live: 0, strip: 5 }))
    .move(at(10, 0, { distance: 40 }), 3)
    .cue(4, { live: 1, mode: "subsystems", dissolve: 1.5 })
    .move(at(20, 0, { distance: 30 }), 4)
    .hold(2);
  const keys = s.toJSON().camera;
  const byT = t => keys.find(k => k.t === t);
  assert.equal(byT(3).strip, 5, "a move keeps carried values");
  assert.equal(byT(3).live, 0, "carried before the cue");
  assert.ok(!("live" in byT(7)) && !("live" in byT(9)), "a cue's value is not overwritten by stale copies");
  assert.ok(!("mode" in byT(3)) && !("mode" in byT(7)), "mode applies once");
  const path = viewer.camera.cameraPath(keys);
  assert.equal(path.scalar("live", 8, 0), 1);
  assert.equal(path.step("mode", 8, "stack"), "subsystems");
}

// Voice-over: planned lines estimate their length; measured timing wins;
// lines never land on screen as captions.
{
  const { voiceOver, spokenWords } = await import("../../tools/film/story.mjs");
  assert.equal(spokenWords("This is my base RD32I chip."), 9);
  assert.equal(spokenWords("a five-stage, RISC-V design"), 6);
  const planned = voiceOver();
  planned.line("a", "One two three four five six seven", 1);
  assert.ok(planned.end("a") > 3 && planned.end("a") < 4);
  const measured = voiceOver({ timing: { a: { start: 2, end: 6.5 } } });
  measured.line("a", "One two three", 1);
  assert.deepEqual([measured.start("a"), measured.end("a")], [2, 6.5]);
  const s = new Shot({ time: [[0, 0], [8, 8]], trace: { from: 0, to: 8 } })
    .open(at(0, 0, { distance: 50 })).hold(8).voice(measured)
    .callout("Execute", ["execute", "alu"], 1, 2.5, { tag: "EX" });
  const json = s.toJSON();
  assert.equal(json.voiceover[0].text, "One two three");
  assert.ok(!json.captions && !json.titles, "voice-over is never drawn");
  assert.deepEqual(json.labels[0].groups, ["execute", "alu"]);
  const late = new Shot({ time: [[0, 0], [4, 4]] }).open(at(0, 0, { distance: 50 })).hold(4).voice(measured);
  assert.throws(() => late.toJSON(), /after the shot/);
}
