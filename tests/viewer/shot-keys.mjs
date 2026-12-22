// The shot-key tables are the one declaration of what a shot can set on the
// camera and renderer. Check that resolvers enforce them, that every value
// the runtimes read is declared there, and that the generated reference in
// docs/architecture/shot-keys.md is current.
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import viewer from "../../tools/viewer/node.cjs";

const root = fileURLToPath(new URL("../../", import.meta.url));
const { FILM_KEYS, LINEUP_RING_KEYS, LINEUP_VIEW_KEYS, checkShotKey, keyDefault } = viewer;

// Film shots: unknown keys and out-of-range values fail with the key's name.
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
const film = (extra) =>
  viewer.resolveFilmShot({}, { ...base, camera: [{ ...base.camera[0], ...extra }] }, bake);
film({
  fov: 30,
  screen: 0.4,
  strip: 0.36,
  fade: 0,
  mode: "die",
  dissolve: 1,
  focus: [1, 1, 1, 1, 1, 1, 1],
});
for (const [bad, message] of [
  [{ elevaton: 30 }, /unknown key elevaton/],
  [{ fov: -5 }, /fov must be above 0/],
  [{ strip: "x" }, /strip must be a number/],
  [{ bloom: -1 }, /bloom must be from 0/],
  [{ spacing: 0 }, /spacing must be above 0/],
  [{ screen: 1.5 }, /screen must be from -1 to 1/],
  [{ fade: 2 }, /fade must be from 0 to 1/],
  [{ mode: "x" }, /mode must be one of/],
  [{ dissolve: 1 }, /dissolve needs a mode/],
  [{ lift: [0, 0] }, /seven stage values/],
  [{ through: 1 }, /through must be true or false/],
])
  assert.throws(() => film(bad), message, JSON.stringify(bad));

// Lineups: ring and chip-view keys are checked against their own tables.
const lineup = (extra) =>
  viewer.resolveLineupShot(
    {},
    {
      kind: "lineup",
      width: 64,
      height: 36,
      fps: 10,
      duration: 1,
      chips: [{ id: "a", bundle: 0 }],
      ...extra,
    },
    1,
  );
lineup({
  ring: [{ t: 0, spin: 30, compare: 0 }],
  views: { a: [{ t: 0, distance: 2, mode: "subsystems", dissolve: 1 }] },
});
assert.equal(lineup({}).layout, "ring");
assert.equal(lineup({ layout: "row", ring: [{ t: 0, rowScale: 0.94, rowY: 0.7 }] }).layout, "row");
assert.throws(() => lineup({ layout: "grid" }), /must be ring or row/);
assert.throws(
  () => lineup({ layout: "row", ring: [{ t: 0, rowScale: 0 }] }),
  /rowScale must be above 0/,
);
assert.throws(() => lineup({ ring: [{ t: 0, spni: 3 }] }), /unknown key spni/);
assert.throws(() => lineup({ ring: [{ t: 0, compare: 2 }] }), /compare must be from 0 to 1/);
assert.throws(() => lineup({ views: { a: [{ t: 0, distance: 0 }] } }), /distance must be above 0/);
assert.throws(
  () => lineup({ chips: [{ id: "a", bundle: 0, view: { zoom: 2 } }] }),
  /unknown key zoom/,
);

// Defaults: copies, and only for declared keys.
const focus = keyDefault(FILM_KEYS, "focus");
focus[0] = 9;
assert.equal(keyDefault(FILM_KEYS, "focus")[0], 1, "defaults are copied");
assert.throws(() => keyDefault(FILM_KEYS, "nope"), /Undeclared/);
assert.throws(() => checkShotKey(FILM_KEYS, { t: 0, nope: 1 }, "x"), /unknown key nope/);

// Every value a runtime reads by name is declared in the table it reads from.
const read = (file, pattern) =>
  [...readFileSync(root + file, "utf8").matchAll(pattern)].map((m) => m[1]);
const declared = (table, names, where) =>
  names.forEach((n) => assert.ok(Object.hasOwn(table, n), where + " reads undeclared key " + n));
declared(FILM_KEYS, read("tools/viewer/film.js", /value\("(\w+)"/g), "film.js");
declared(
  FILM_KEYS,
  read("tools/viewer/film.js", /keys\.(?:scalar|vector|step)\("(\w+)"/g),
  "film.js",
);
declared(
  FILM_KEYS,
  read("tools/viewer/camera/keys.js", /keyDefault\(FILM_KEYS, "(\w+)"/g),
  "camera/keys.js",
);
declared(LINEUP_RING_KEYS, read("tools/viewer/lineup.js", /ringValue\("(\w+)"/g), "lineup.js ring");
declared(LINEUP_VIEW_KEYS, read("tools/viewer/lineup.js", /k\.scalar\("(\w+)"/g), "lineup.js view");
assert.ok(
  read("tools/viewer/film.js", /value\("(\w+)"/g).length > 15,
  "the scan sees film.js reads",
);

// Every checked-in shot resolves its camera keys against the table.
for (const file of readdirSync(root + "tools/film/shots"))
  for (const key of JSON.parse(readFileSync(root + "tools/film/shots/" + file, "utf8")).camera ??
    [])
    checkShotKey(FILM_KEYS, key, file + " key at " + key.t + " s:");

// A shot opens on its first mode, even when that key carries a dissolve.
const modeAt =
  viewer.filmModeAt ??
  (() => {
    throw Error("filmModeAt not exported");
  });
assert.deepEqual(modeAt([{ t: 0, mode: "die", dissolve: 0.8 }], 0.1), { name: "die", mix: 1 });
const two = [
  { t: 0, mode: "die", dissolve: 0.8 },
  { t: 1, mode: "stack", dissolve: 0.5 },
];
assert.equal(modeAt(two, 1.25).from, "die", "later mode keys still dissolve");

// The generated reference is current.
execFileSync(process.execPath, [root + "tools/film/keys.mjs", "--check"], { stdio: "inherit" });
