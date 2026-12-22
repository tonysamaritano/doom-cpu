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
// explode, strip, ...) is a scene value that follows the camera. `screen`
// places the target across the frame (-1 left edge, 0 centre, 1 right edge)
// by shifting the lens, so a die can sit beside a title. depth() makes a mark
// anywhere from the whole die down to one gate's transistors.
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
import viewer from "../viewer/node.cjs";

const POSE = ["anchor", "at", "distance", "azimuth", "elevation", "targetHeight"];
const STEPS = new Set(["mode", "io", "dissolve"]);

export function mark(anchor, framing = {}) {
  const base = typeof anchor === "string" ? { anchor } : { at: anchor };
  const m = {
    ...Object.fromEntries(
      ["azimuth", "elevation", "targetHeight"].map((n) => [
        n,
        viewer.keyDefault(viewer.FILM_KEYS, n),
      ]),
    ),
    ...base,
    ...framing,
  };
  if (!(m.distance > 0)) throw Error("A mark needs a positive distance");
  return m;
}
// A mark at a depth between the whole die (0) and one gate's transistors (1),
// for a fly in or out that can stop anywhere: "die", "block", "cell" and
// "transistor" name the usual stops. Distance zooms exponentially from the die
// framing to the gate, and the metal etches away only in the last stretch
// (strip is the delayering height in real µm). Only the stack view etches, so
// from cell depth down the mark switches to it, dissolving over `dissolve`
// seconds; shallower marks show `mode` (default die). `target` is the anchor
// the camera dives into; the whole-die framing centres the die. Other framing
// fields (azimuth, elevation, screen, ...) pass through.
export const DEPTHS = { die: 0, block: 0.45, cell: 0.85, transistor: 1 };
const ABOVE_METAL = 12,
  GATES = 0.36,
  GATE_DISTANCE = 8;
export function depth(layout, target, level, { mode = "die", dissolve = 0.8, ...framing } = {}) {
  const d = typeof level === "string" ? DEPTHS[level] : level;
  if (!(d >= 0 && d <= 1)) throw Error("Depth is 0–1 or one of " + Object.keys(DEPTHS).join(", "));
  const [x0, y0, x1, y1] = layout.die;
  const whole = Math.max(x1 - x0, y1 - y0) * 1.6;
  const lerp = (a, b, k) => Math.exp(Math.log(a) + (Math.log(b) - Math.log(a)) * k);
  const etch = Math.max(0, (d - DEPTHS.cell) / (1 - DEPTHS.cell));
  return mark(d === 0 ? "die" : target, {
    distance: lerp(whole, GATE_DISTANCE, d),
    spacing: 1 + d,
    strip: d < DEPTHS.cell ? 1e3 : lerp(ABOVE_METAL, GATES, etch),
    mode: d < DEPTHS.cell ? mode : "stack",
    dissolve,
    ...framing,
  });
}
// Variations on a mark.
export const closer = (m, factor, extra = {}) => ({
  ...m,
  distance: m.distance / factor,
  ...extra,
});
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
    out.pos = [
      out.look[0] + h * Math.sin(m.azimuth * DEG),
      out.look[1] - h * Math.cos(m.azimuth * DEG),
      out.look[2] + m.distance * Math.sin(m.elevation * DEG),
    ];
    delete out.targetHeight;
  }
  return out;
}

// The current framing with a mark's changes; a new target replaces the old one.
function combine(current, m) {
  const out = { ...current, ...m };
  if ("at" in m && !("anchor" in m)) delete out.anchor;
  if ("anchor" in m && !("at" in m)) delete out.at;
  return out;
}

export class Shot {
  constructor({ title = "Die film", fps = 30, time, ...rest } = {}) {
    if (!time) throw Error("A shot needs trace time keys, e.g. [[0, 0], [12, 79]]");
    Object.assign(this, {
      title,
      fps,
      time,
      rest,
      camera: [],
      captions: [],
      now: 0,
      current: null,
    });
  }
  // Scene values carry from framing to framing so a hold or a move keeps them.
  // Step values (mode, io, dissolve) apply once. A carried copy gives way to
  // a cue that changed the value since it was set (see toJSON).
  #push(m, t, extra = {}, explicit = Object.keys(m)) {
    if (this.camera.length && t <= this.now)
      throw Error(`Camera key at ${t}s must come after ${this.now}s`);
    if (this.camera.some((k) => Math.abs(k.t - t) < 1e-4))
      throw Error(`A cue already sits at ${t}s`);
    this.pose = { ...key(m, t), ...extra };
    const carried = new Set();
    for (const name of Object.keys(m)) {
      if (POSE.includes(name) || name === "at" || explicit.includes(name)) continue;
      if (STEPS.has(name)) delete this.pose[name];
      else carried.add(name);
    }
    (this.carried ??= new Map()).set(this.pose, carried);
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
    return this.#push({ ...this.current, ...values }, this.now + seconds, {}, Object.keys(values));
  }
  move(m, seconds) {
    return this.#push(combine(this.current, m), this.now + seconds, {}, Object.keys(m));
  }
  fly(marks, seconds, { ramp = 0.3 } = {}) {
    if (!marks.length) throw Error("fly() needs marks");
    const start = this.pose;
    const t0 = this.now;
    if (marks.length === 1) start.flight = true;
    // Through-key times are placeholders: the runtime places them where the
    // steady pace reaches each mark.
    marks.forEach((m, i) =>
      this.#push(
        combine(this.current, m),
        t0 + (seconds * (i + 1)) / marks.length,
        i < marks.length - 1 ? { through: true } : {},
        Object.keys(m),
      ),
    );
    start.ramp = ramp;
    return this;
  }
  push(factor, seconds, extra) {
    return this.move(closer(this.current, factor, extra), seconds);
  }
  pull(factor, seconds, extra) {
    return this.move(closer(this.current, 1 / factor, extra), seconds);
  }
  orbitBy(degrees, seconds, extra) {
    return this.move(orbit(this.current, degrees, extra), seconds);
  }
  crane(elevation, seconds, extra) {
    return this.move(raise(this.current, elevation, extra), seconds);
  }
  cut(m) {
    this.pose.ease = false;
    return this.#push(m, this.now + 1 / this.fps);
  }
  set(values) {
    Object.assign(this.pose, values);
    Object.assign(this.current, values);
    for (const name of Object.keys(values)) this.carried?.get(this.pose)?.delete(name);
    return this;
  }
  // Scene values at an absolute time, independent of the camera's moves
  // (an etch that starts mid-move, a mode change, a bloom pulse).
  cue(t, values) {
    if (POSE.some((name) => name in values) || "pos" in values || "look" in values)
      throw Error("cue() sets scene values; frame the camera with a mark");
    const same = this.camera.find((k) => Math.abs(k.t - t) < 1e-4);
    if (same) Object.assign(same, values);
    else {
      this.camera.push({ t: +t.toFixed(4), ...values });
      this.camera.sort((a, b) => a.t - b.t);
    }
    return this;
  }
  // A redline callout naming subsystems on the exploded stack: { text, tag,
  // groups, from, to, emphasis, focus, side, margin, rise, color }. `color`
  // is "subsystem" (the first group's chip colour), a CSS colour or [r, g, b]. It stays up
  // until `to`, following the camera; `focus` limits its emphasis to the
  // reveal.
  callout(text, groups, from, to, extra = {}) {
    if (!(to > from)) throw Error(`Callout ${text} needs from < to`);
    (this.labels ??= []).push({
      from: +from.toFixed(3),
      to: +to.toFixed(3),
      text,
      groups,
      emphasis: 1,
      ...extra,
    });
    return this;
  }
  // Record the voice-over plan (tools/film/story.mjs); it is never drawn.
  voice(vo) {
    this.vo = vo;
    return this;
  }
  caption(text, from, to) {
    this.captions.push({ from, to, text });
    return this;
  }
  toJSON() {
    const end = this.time.at(-1)[0];
    if (end < this.now)
      throw Error(`Trace time keys end at ${end}s but the camera runs to ${this.now}s`);
    // Drop carried copies that a cue has since overridden.
    const camera = this.camera.map((k) => ({ ...k }));
    this.camera.forEach((k, i) => {
      for (const name of this.carried?.get(k) ?? []) {
        const pose = (c) => this.carried.has(c);
        const source = this.camera.findLast(
          (s) => s.t < k.t && name in s && pose(s) && !this.carried.get(s).has(name),
        );
        const cued = this.camera.some(
          (c) => !pose(c) && name in c && c.t > (source?.t ?? -Infinity) && c.t < k.t,
        );
        if (cued) delete camera[i][name];
      }
    });
    const shot = {
      title: this.title,
      ...this.rest,
      fps: this.fps,
      duration: +Math.max(end, this.now).toFixed(4),
      time: this.time,
      camera,
    };
    if (this.captions.length) shot.captions = this.captions;
    if (this.labels) shot.labels = this.labels;
    if (this.vo) {
      shot.voiceover = this.vo.list();
      const late = shot.voiceover.find((l) => l.end > shot.duration);
      if (late) throw Error(`Voice-over ${late.id} ends at ${late.end}s, after the shot`);
    }
    return shot;
  }
}

// A lineup shot (tools/viewer/lineup.js): chips on a turntable ring, then
// two of them lifted out side by side. Ring and chip keys carry their values
// forward like Shot framings: each key holds every value set so far, so a
// value changes only between the keys that change it.
export class Lineup {
  // `size` { width, height, fps } overrides the render format; `preview` is 960×540.
  constructor({ title = "Lineup", duration, preview = false, size, bundles, layout }) {
    this.json = {
      kind: "lineup",
      title,
      bundles: [...bundles],
      chips: [],
      ring: [],
      views: {},
      ...(layout ? { layout } : {}),
      ...(preview ? { width: 960, height: 540 } : {}),
      ...size,
      ...(duration ? { duration } : {}),
    };
    this.state = { ring: {}, views: {} };
  }
  // `fps` shows a measured frame rate; `note` replaces the stats line while
  // the rate shows; `die` [w, h] µm simulates a die size.
  chip(id, { name = id, bundle = 0, color, fps, note, die, redact = [], view } = {}) {
    this.json.chips.push({
      id,
      name,
      bundle,
      ...(color ? { color } : {}),
      ...(fps ? { fps } : {}),
      ...(note ? { note } : {}),
      ...(die ? { die } : {}),
      redact,
      ...(view ? { view } : {}),
    });
    return this;
  }
  #key(list, state, t, values) {
    if (list.length && t < list.at(-1).t) throw Error(`Key at ${t} s is before ${list.at(-1).t} s`);
    const { mode, dissolve, ...carried } = values;
    Object.assign(state, carried);
    const key = {
      t: +t.toFixed(3),
      ...state,
      ...(mode ? { mode } : {}),
      ...(dissolve ? { dissolve } : {}),
    };
    if (list.length && list.at(-1).t === key.t) list[list.length - 1] = { ...list.at(-1), ...key };
    else list.push(key);
    return this;
  }
  // Ring values: spin (degrees), radius, tilt, distance, scale (sprite size),
  // lift (ring height in frame), card (ring card size, 1 = comparison),
  // rowScale and rowY (horizontal layout), compare, callout, fade.
  ring(t, values) {
    return this.#key(this.json.ring, this.state.ring, t, values);
  }
  // Chip values: mode (+ dissolve), azimuth, elevation, distance, explode,
  // emphasis, select, redactName, redactStats, redactFps, stage, stageX,
  // stageY, stageSize, opacity, card, rate, focus, aim.
  view(id, t, values) {
    this.state.views[id] ??= {};
    return this.#key((this.json.views[id] ??= []), this.state.views[id], t, values);
  }
  compare(chips, { highlight = "auto" } = {}) {
    this.json.compare = { chips, highlight };
    return this;
  }
  toJSON() {
    const end = Math.max(
      ...this.json.ring.map((k) => k.t),
      ...Object.values(this.json.views)
        .flat()
        .map((k) => k.t),
    );
    return { duration: +end.toFixed(3), ...this.json };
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
    if (
      !master ||
      layout.macroClass.get(master) !== "CORE" ||
      /^(CLKBUF|FILL|TAP|ANTENNA)/.test(master)
    )
      continue;
    toggles.set(cell, (toggles.get(cell) ?? 0) + changes.length);
  }
  return [...toggles]
    .sort((a, b) => b[1] - a[1])
    .slice(0, count)
    .map(([cell, n]) => {
      const [name, master, x, y, w, h] = layout.cells[cell];
      return {
        anchor: "cell:" + name,
        master,
        toggles: n,
        centre: [+(x + w / 2).toFixed(2), +(y + h / 2).toFixed(2)],
      };
    });
}

export { POSE };
