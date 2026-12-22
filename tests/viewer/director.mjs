// The shot API writes keys the film runtime accepts: cues sit between camera
// moves, flights mark their middle keys, and the resolved path passes through
// every mark smoothly.
import assert from "node:assert/strict";
import viewer from "../../tools/viewer/node.cjs";
import { DEPTHS, Lineup, Shot, depth, mark, orbit } from "../../tools/film/director.mjs";

const at = (x, y, framing) => mark([x, y, 0], framing);
const shot = new Shot({
  title: "t",
  time: [
    [0, 0],
    [12, 10],
  ],
  trace: { from: 0, to: 10 },
})
  .open(at(10, 10, { distance: 4, strip: 12 }))
  .move(orbit(at(10, 10, { distance: 6, strip: 0.36 }), 30), 3)
  .fly([at(40, 30, { distance: 80, strip: 12 }), at(100, 100, { distance: 900, strip: 1000 })], 7)
  .hold(2)
  .cue(1, { bloom: 1.4 });
const json = shot.toJSON();
const times = json.camera.map((k) => k.t);
assert.deepEqual(
  times,
  [...times].sort((a, b) => a - b),
  "keys in time order",
);
assert.equal(json.camera.find((k) => k.t === 1).bloom, 1.4);
assert.ok(!("pos" in json.camera.find((k) => k.t === 1)), "a cue does not move the camera");
assert.equal(json.camera.filter((k) => k.through).length, 1);
assert.throws(() => shot.cue(5, { distance: 3 }), /scene values/);
assert.throws(() =>
  new Shot({
    time: [
      [0, 0],
      [1, 1],
    ],
  })
    .open(at(0, 0, { distance: 1 }))
    .move(at(0, 0, { distance: 2 }), 0),
);

const path = viewer.camera.cameraPath(json.camera);
const motion = viewer.camera.pathMotion(path, json.duration, json.fps);
for (const name of ["zoom", "pan", "turn"])
  assert.ok(motion[name].jolt < 0.2, name + " stays smooth");
for (const k of path.keys.filter((k) => k.look)) {
  const { look } = path.at(k.t);
  assert.ok(
    Math.hypot(...look.map((v, i) => v - k.look[i])) < 1e-6 * k.distance + 1e-9,
    "passes mark at " + k.t,
  );
}
// The etch follows the camera: half-way along the strip span it has moved.
const strip = path.scalar("strip", 2, undefined);
assert.ok(strip < 12 && strip > 0.36, "strip interpolates during the move");

// Carried scene values hold through moves, give way to cues, and step values
// (mode) apply once.
{
  const s = new Shot({
    time: [
      [0, 0],
      [10, 10],
    ],
    trace: { from: 0, to: 10 },
  })
    .open(at(0, 0, { distance: 50, mode: "die", live: 0, strip: 5 }))
    .move(at(10, 0, { distance: 40 }), 3)
    .cue(4, { live: 1, mode: "subsystems", dissolve: 1.5 })
    .move(at(20, 0, { distance: 30 }), 4)
    .hold(2);
  const keys = s.toJSON().camera;
  const byT = (t) => keys.find((k) => k.t === t);
  assert.equal(byT(3).strip, 5, "a move keeps carried values");
  assert.equal(byT(3).live, 0, "carried before the cue");
  assert.ok(
    !("live" in byT(7)) && !("live" in byT(9)),
    "a cue's value is not overwritten by stale copies",
  );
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
  const s = new Shot({
    time: [
      [0, 0],
      [8, 8],
    ],
    trace: { from: 0, to: 8 },
  })
    .open(at(0, 0, { distance: 50 }))
    .hold(8)
    .voice(measured)
    .callout("Execute", ["execute", "alu"], 1, 2.5, { tag: "EX" });
  const json = s.toJSON();
  assert.equal(json.voiceover[0].text, "One two three");
  assert.ok(!json.captions && !json.titles, "voice-over is never drawn");
  assert.deepEqual(json.labels[0].groups, ["execute", "alu"]);
  const late = new Shot({
    time: [
      [0, 0],
      [4, 4],
    ],
  })
    .open(at(0, 0, { distance: 50 }))
    .hold(4)
    .voice(measured);
  assert.throws(() => late.toJSON(), /after the shot/);
}

// A lineup carries ring and chip values between keys, keeps a mode and its
// dissolve on their own key, and resolves as the lineup runtime reads it.
{
  const lineup = new Lineup({ title: "Coming up", bundles: ["a.zip"], preview: true })
    .chip("a", { name: "RD32I", die: [800, 800], fps: 3.9 })
    .chip("b", { name: "RD32IM", redact: ["stats", "fps"] })
    .compare(["a", "b"], { highlight: ["muldiv"] })
    .ring(0, { spin: 0, compare: 0, fade: 0 })
    .ring(1, { fade: 1 })
    .ring(4, { spin: -36, compare: 1 })
    .view("b", 0, { elevation: 90, redactStats: 1 })
    .view("b", 4, { mode: "subsystems", dissolve: 1, redactStats: 0 });
  const json = lineup.toJSON();
  assert.equal(json.duration, 4);
  assert.deepEqual(json.ring[1], { t: 1, spin: 0, compare: 0, fade: 1 });
  assert.deepEqual(json.views.b[1], {
    t: 4,
    elevation: 90,
    redactStats: 0,
    mode: "subsystems",
    dissolve: 1,
  });
  const edit = viewer.resolveLineupShot({ width: 1920, height: 1080, fps: 30 }, json, 1);
  assert.equal(edit.width, 960);
  assert.deepEqual(edit.chips[1].redact, ["stats", "fps"]);
  assert.deepEqual([edit.chips[0].die, edit.chips[0].fps], [[800, 800], 3.9]);
  assert.equal(edit.chips[0].view.mode, "die");
  assert.throws(() => lineup.ring(2, {}), /before/);
  const resolve = (shot) =>
    viewer.resolveLineupShot({ width: 960, height: 540, fps: 30 }, { ...json, ...shot }, 1);
  assert.throws(() => resolve({ chips: [{ id: "a", bundle: 1 }] }), /missing bundle/);
  assert.throws(
    () =>
      resolve({
        chips: [
          { id: "a", bundle: 0 },
          { id: "a", bundle: 0 },
        ],
      }),
    /unique/,
  );
  assert.throws(() => resolve({ chips: [{ id: "a", bundle: 0, redact: ["cells"] }] }), /redacts/);
  assert.throws(() => resolve({ chips: [{ id: "a", bundle: 0, fps: 0 }] }), /fps/);
  assert.throws(() => resolve({ chips: [{ id: "a", bundle: 0, die: [800] }] }), /die is/);
  assert.throws(() => resolve({ compare: { chips: ["a", "a"] } }), /two different chips/);
  assert.throws(
    () => resolve({ compare: { chips: ["a", "b"], highlight: ["warp"] } }),
    /highlight/,
  );
  assert.throws(() => resolve({ views: { z: [] } }), /unknown chip/);
  assert.throws(() => resolve({ ring: [{ t: 1 }, { t: 0 }] }), /increasing/);
  assert.throws(() => resolve({ views: { a: [{ t: 0, mode: "cycle" }] } }), /die, subsystems/);
}

// Comparisons measure what changed: largest growth first, and the improved
// subsystem is never the clock tree, pads or unclassified logic.
{
  const a = { subsystems: { fetch: 800, muldiv: 0, clock: 100, io: 50, other: 40 } };
  const b = { subsystems: { fetch: 790, muldiv: 2400, clock: 3000, io: 50, other: 900 } };
  const deltas = viewer.subsystemDeltas(a, b);
  assert.deepEqual(
    deltas.map((d) => [d.id, d.cells]),
    [
      ["clock", 2900],
      ["muldiv", 2400],
      ["other", 860],
      ["fetch", -10],
    ],
  );
  assert.equal(viewer.improvedSubsystem(deltas).id, "muldiv");
  assert.equal(viewer.improvedSubsystem(viewer.subsystemDeltas(a, a)), null);
}

// depth(): the whole die centres the die in the chosen mode; deeper marks zoom
// exponentially toward one gate and switch to the etchable stack at cell depth.
{
  const layout = { die: [0, 0, 800, 800] };
  const whole = depth(layout, "cell:x", "die", { screen: 0.4 });
  assert.equal(whole.anchor, "die");
  assert.equal(whole.mode, "die");
  assert.equal(whole.screen, 0.4);
  const gate = depth(layout, "cell:x", "transistor");
  assert.equal(gate.anchor, "cell:x");
  assert.equal(gate.mode, "stack");
  assert.ok(Math.abs(gate.strip - 0.36) < 1e-9, "transistors etched bare");
  const mid = depth(layout, "cell:x", 0.5);
  assert.ok(
    Math.abs(Math.log(mid.distance) - (Math.log(whole.distance) + Math.log(gate.distance)) / 2) <
      1e-9,
    "halfway is halfway in zoom",
  );
  assert.equal(mid.strip, 1e3, "metal stays on above cell depth");
  assert.equal(depth(layout, "cell:x", "cell").mode, "stack");
  assert.equal(depth(layout, "cell:x", "block").mode, "die");
  assert.ok(DEPTHS.block < DEPTHS.cell);
  assert.throws(() => depth(layout, "cell:x", "atom"), /Depth/);
  assert.throws(() => depth(layout, "cell:x", 1.5), /Depth/);
}
