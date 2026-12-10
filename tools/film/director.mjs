// Write die-film camera work as code. A Shot keeps a playhead and the current
// framing; each call adds a move from there and advances the playhead. The
// result is an ordinary shot JSON (tools/film/shots/), so the film runtime,
// the director page and review.mjs all read what a script wrote.
//
//   const s = new Shot({ title: "Gate to chip", time: [[0, 0], [14, 79]] });
//   const gate = mark("cell:soc.core.alu._123_", { distance: 3, elevation: 28, spacing: 4 });
//   const chip = mark("die", { distance: 1500, elevation: 72, spacing: 1 });
//   s.open(gate).hold(1.5).fly([orbit(gate, 40), mark("subsystem:alu", { distance: 120 }), chip], 9).hold(2);
//   await writeShot("tools/film/shots/gate-to-chip.json", s);
//
// Framing is a mark: an anchor (`die`, `pad:tx`, `macro:sram0`, `cell:<instance>`,
// `subsystem:<id>`, `art:doom`, or `at: [x, y, height]` in DEF µm) seen from
// `distance` µm at `azimuth` degrees (0 = from the south) and `elevation`
// degrees above the die. Any other field on a mark (fov, spacing, mode,
// explode, strip, ...) is a scene value that follows the camera.
//
// Moves:
//   open(mark)            the first frame
//   hold(seconds)         stay on the current framing
//   move(mark, seconds)   one eased move: settle out of the hold, settle in
//   fly(marks, seconds)   one continuous move through every mark without
//                         stopping; it eases out of the start and into the last
//                         mark and keeps a steady pace between
//   push(factor, s)       move in by factor (distance / factor)
//   pull(factor, s)       move back by factor
//   orbitBy(deg, s)       circle the target; crane(elevation, s) rises or sinks
//   cut(mark)             a hard cut on the next frame
//   set(values)           change scene values from here (mode, io, ...)
//   cue(t, values)        scene values at time t, apart from the camera moves
import { writeFile } from "node:fs/promises";

const POSE = ["anchor", "at", "distance", "azimuth", "elevation", "targetHeight"];

export function mark(anchor, framing = {}) {
  const base = typeof anchor === "string" ? { anchor } : { at: anchor };
  const m = { azimuth: 0, elevation: 55, targetHeight: 0, ...base, ...framing };
  if (!(m.distance > 0)) throw Error("A mark needs a positive distance");
  return m;
}
// Variations on a mark.
export const closer = (m, factor, extra = {}) => ({ ...m, distance: m.distance / factor, ...extra });
export const orbit = (m, degrees, extra = {}) => ({ ...m, azimuth: m.azimuth + degrees, ...extra });
export const raise = (m, elevation, extra = {}) => ({ ...m, elevation, ...extra });

const DEG = Math.PI / 180;
// A camera key for a mark at time t.
function key(m, t) {
  const out = { t: +t.toFixed(4) };
  for (const [name, value] of Object.entries(m)) if (name !== "at") out[name] = value;
  if (m.at) {
    // Literal framing: resolve here; distance and angles keep it on the pose path.
    const h = m.distance * Math.cos(m.elevation * DEG);
    out.look = [m.at[0], m.at[1], m.at[2] ?? m.targetHeight];
    out.pos = [out.look[0] + h * Math.sin(m.azimuth * DEG), out.look[1] - h * Math.cos(m.azimuth * DEG),
      out.look[2] + m.distance * Math.sin(m.elevation * DEG)];
    delete out.targetHeight;
  }
  return out;
}

export class Shot {
  constructor({ title = "Die film", fps = 30, time, ...rest } = {}) {
    if (!time) throw Error("A shot needs trace time keys, e.g. [[0, 0], [12, 79]]");
    Object.assign(this, { title, fps, time, rest, camera: [], captions: [], now: 0, current: null });
  }
  #push(m, t, extra = {}) {
    if (this.camera.length && t <= this.now) throw Error(`Camera key at ${t}s must come after ${this.now}s`);
    if (this.camera.some(k => Math.abs(k.t - t) < 1e-4)) throw Error(`A cue already sits at ${t}s`);
    this.pose = { ...key(m, t), ...extra };
    this.camera.push(this.pose);
    this.camera.sort((a, b) => a.t - b.t);
    this.current = { ...m };
    this.now = t;
    return this;
  }
  open(m) {
    if (this.camera.length) throw Error("open() starts a shot");
    return this.#push(m, 0);
  }
  hold(seconds, values = {}) {
    // Hold the framing; scene values may still change over the hold.
    return this.#push({ ...this.current, ...values }, this.now + seconds);
  }
  move(m, seconds) {
    return this.#push({ ...this.current, ...m }, this.now + seconds);
  }
  fly(marks, seconds, { ramp = 0.3 } = {}) {
    if (!marks.length) throw Error("fly() needs marks");
    const start = this.pose;
    const t0 = this.now;
    if (marks.length === 1) start.flight = true;
    // Through-key times are placeholders: the runtime places them where the
    // steady pace reaches each mark.
    marks.forEach((m, i) => this.#push({ ...this.current, ...m }, t0 + seconds * (i + 1) / marks.length,
      i < marks.length - 1 ? { through: true } : {}));
    start.ramp = ramp;
    return this;
  }
  push(factor, seconds, extra) { return this.move(closer(this.current, factor, extra), seconds); }
  pull(factor, seconds, extra) { return this.move(closer(this.current, 1 / factor, extra), seconds); }
  orbitBy(degrees, seconds, extra) { return this.move(orbit(this.current, degrees, extra), seconds); }
  crane(elevation, seconds, extra) { return this.move(raise(this.current, elevation, extra), seconds); }
  cut(m) {
    this.pose.ease = false;
    return this.#push(m, this.now + 1 / this.fps);
  }
  set(values) {
    Object.assign(this.pose, values);
    Object.assign(this.current, values);
    return this;
  }
  // Scene values at an absolute time, independent of the camera's moves
  // (an etch that starts mid-move, a mode change, a bloom pulse).
  cue(t, values) {
    if (POSE.some(name => name in values) || "pos" in values || "look" in values)
      throw Error("cue() sets scene values; frame the camera with a mark");
    const same = this.camera.find(k => Math.abs(k.t - t) < 1e-4);
    if (same) Object.assign(same, values);
    else {
      this.camera.push({ t: +t.toFixed(4), ...values });
      this.camera.sort((a, b) => a.t - b.t);
    }
    return this;
  }
  caption(text, from, to) { this.captions.push({ from, to, text }); return this; }
  toJSON() {
    const end = this.time.at(-1)[0];
    if (end < this.now) throw Error(`Trace time keys end at ${end}s but the camera runs to ${this.now}s`);
    const shot = { title: this.title, ...this.rest, fps: this.fps, duration: +Math.max(end, this.now).toFixed(4),
      time: this.time, camera: this.camera };
    if (this.captions.length) shot.captions = this.captions;
    return shot;
  }
}

export async function writeShot(path, shot) {
  await writeFile(path, JSON.stringify(shot.toJSON(), null, 1) + "\n");
  return path;
}

// Gates worth landing on: standard cells ranked by how often the nets they
// drive toggle in the bake.
export function busiestGates(layout, bake, count = 10) {
  const toggles = new Map();
  // Each baked net is [layout net, initial value, toggle ticks, driver cell].
  for (const [, , changes, cell] of bake.nets) {
    const master = layout.cells[cell]?.[1];
    if (!master || layout.macroClass.get(master) !== "CORE" || /^(CLKBUF|FILL|TAP|ANTENNA)/.test(master)) continue;
    toggles.set(cell, (toggles.get(cell) ?? 0) + changes.length);
  }
  return [...toggles].sort((a, b) => b[1] - a[1]).slice(0, count).map(([cell, n]) => {
    const [name, master, x, y, w, h] = layout.cells[cell];
    return { anchor: "cell:" + name, master, toggles: n, centre: [+(x + w / 2).toFixed(2), +(y + h / 2).toFixed(2)] };
  });
}

export { POSE };
