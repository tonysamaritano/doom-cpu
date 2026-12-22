"use strict";

// Time: how a frame index becomes a trace tick, and the one loop that draws.
//
// Two edit formats map frames to ticks. A die-film shot maps seconds to ticks
// piecewise linearly (`time` keys), and a 2D activity edit plays ordered shots,
// each a tick range over a frame count. Both resolve here so the film, the app
// and the 2D player agree on which tick a frame shows.

// ---- Die-film shots ---------------------------------------------------------
// Merge a shot over the defaults and check it against the bake it will play.
// Shared by the packager and the director's live shot reload.
function resolveFilmShot(defaults, shot, activity, layout) {
  const object = (v) => v !== null && typeof v === "object" && !Array.isArray(v);
  function merge(base, override) {
    if (!object(base) || !object(override)) return override;
    return Object.fromEntries(
      [...new Set([...Object.keys(base), ...Object.keys(override)])].map((key) => [
        key,
        Object.hasOwn(override, key) ? merge(base[key], override[key]) : base[key],
      ]),
    );
  }
  const edit = merge(merge(STACK_RENDER_DEFAULTS, defaults), shot);
  if (
    activity.format !== "doom-cpu.film-activity.v3" ||
    edit.trace?.from !== activity.from ||
    edit.trace?.to !== activity.to
  )
    throw Error("Shot needs a different activity bake. Rebuild its film target.");
  for (const key of ["width", "height", "fps"])
    if (!Number.isSafeInteger(edit[key]) || edit[key] <= 0) throw Error("Invalid shot " + key);
  if (!Number.isFinite(edit.duration) || Math.round(edit.duration * edit.fps) < 1)
    throw Error("Invalid shot duration");
  const validWrite = (write) =>
    write && [write.pc, write.rd, write.data].every(Number.isSafeInteger);
  const matchesWrite = (r, write) =>
    r.write === 1 && r.pc === write.pc && r.rd === write.rd && r.data === write.data;
  if (Object.hasOwn(edit, "requiredWrite")) {
    const write = edit.requiredWrite;
    if (
      !validWrite(write) ||
      !Number.isSafeInteger(write.at) ||
      write.at < 0 ||
      write.at > activity.to - activity.from
    )
      throw Error("Invalid requiredWrite for this bake");
    if (!activity.retirements.some((r) => r.at === write.at && matchesWrite(r, write)))
      throw Error("Missing required committed write at trace tick " + write.at);
  }
  if (!Array.isArray(edit.time) || !edit.time.length) throw Error("Missing time keys");
  edit.time = edit.time.map(([second, cue]) => {
    if (typeof cue === "number") return [second, cue];
    const write = cue?.firstWrite;
    if (!validWrite(write)) throw Error("Invalid firstWrite cue at " + second + " s");
    const match = activity.retirements.find((r) => r.at >= 0 && matchesWrite(r, write));
    if (!match) throw Error("Missing committed write for film cue at " + second + " s");
    return [second, match.at];
  });
  if (
    edit.time.some(
      ([t, tick], i) =>
        !Number.isFinite(t) ||
        !Number.isFinite(tick) ||
        tick < 0 ||
        tick > activity.to - activity.from ||
        (i && t <= edit.time[i - 1][0]),
    )
  )
    throw Error("Invalid time keys for this bake");
  if (
    !Array.isArray(edit.camera) ||
    !edit.camera.length ||
    edit.camera.some((key, i) => !Number.isFinite(key.t) || (i && key.t <= edit.camera[i - 1].t))
  )
    throw Error("Invalid camera key times");
  // Every camera key is declared in shot-keys.js, with its range.
  edit.camera.forEach((key) => checkShotKey(FILM_KEYS, key, "Camera key at " + key.t + " s:"));
  if (edit.camera.some((k) => "anchor" in k || "io" in k)) {
    if (!layout) throw Error("Camera anchors require the physical layout");
    const anchors = layoutAnchors(layout);
    for (const key of edit.camera) {
      if (
        "io" in key &&
        (typeof key.io !== "string" ||
          !/^(pad|pin):/.test(key.io) ||
          !layoutAnchor(layout, key.io, anchors))
      )
        throw Error("Unknown I/O target " + key.io);
    }
    edit.camera = edit.camera.map((k) => ("anchor" in k ? anchoredKey(k, layout, anchors) : k));
  }
  for (const name of ["pos", "look"]) {
    const keys = edit.camera.filter((k) => name in k);
    if (
      !keys.length ||
      keys.some(
        (k) => !Array.isArray(k[name]) || k[name].length !== 3 || !k[name].every(Number.isFinite),
      )
    )
      throw Error("Invalid camera " + name);
  }
  // Stage labels hang from pipeline occupancy; callouts name subsystems.
  const stageLabels = (edit.labels ?? []).filter((l) => !("groups" in l));
  if ((edit.strip || stageLabels.length) && !activity.pipeline)
    throw Error("Bake has no pipeline occupancy");
  if (stageLabels.some((l) => !Number.isInteger(l.stage) || l.stage < 0 || l.stage > 6))
    throw Error("Invalid label stage");
  const known = new Set(SUBSYSTEMS.groups.map((g) => g.id));
  for (const label of edit.labels ?? []) {
    if (!("groups" in label)) continue;
    if (
      !Array.isArray(label.groups) ||
      !label.groups.length ||
      label.groups.some((id) => !known.has(id))
    )
      throw Error("Unknown subsystem in callout " + JSON.stringify(label.text));
    if (!(label.to > label.from))
      throw Error("Callout " + JSON.stringify(label.text) + " needs from < to");
    if ("focus" in label && !(label.focus > 0))
      throw Error("Callout " + JSON.stringify(label.text) + " needs a positive focus");
    if ("side" in label && label.side !== -1 && label.side !== 1)
      throw Error("Callout side is -1 (left) or 1 (right)");
    if (
      "color" in label &&
      !(
        typeof label.color === "string" ||
        (Array.isArray(label.color) &&
          label.color.length === 3 &&
          label.color.every((v) => v >= 0 && v <= 1))
      )
    )
      throw Error('Callout color is "subsystem", a CSS colour or [r, g, b] in 0–1');
  }
  if (
    edit.readouts &&
    [
      "clk",
      "reset",
      "retire_valid",
      "retire_pc",
      "wb_write",
      "wb_rd",
      "wb_data",
      "imem_req_addr",
    ].some((name) => activity.readouts[name]?.initial == null)
  )
    throw Error("Missing architectural readouts");
  return edit;
}
function filmTickAt(keys, t) {
  const i = keys.findLastIndex((k) => k[0] <= t);
  if (i < 0) return keys[0][1];
  if (i >= keys.length - 1) return keys.at(-1)[1];
  const [t0, k0] = keys[i],
    [t1, k1] = keys[i + 1];
  return k0 + ((k1 - k0) * (t - t0)) / (t1 - t0);
}

// ---- Activity edits (doom-cpu.activity.v1) ----------------------------------
function eventIndex(channel, tick) {
  let left = 0,
    right = channel.events.length;
  while (left < right) {
    const middle = Math.floor((left + right) / 2);
    if (channel.events[middle][0] <= tick) left = middle + 1;
    else right = middle;
  }
  return left - 1;
}

function sample(channel, tick) {
  return channel.events[eventIndex(channel, tick)]?.[1] ?? "x".repeat(channel.width);
}

function traceTick(shot, localFrame) {
  if (shot.ticks) return shot.ticks[localFrame];
  return (
    shot.from + Math.round(((shot.to - shot.from) * localFrame) / Math.max(1, shot.frames - 1))
  );
}

function shotTimeline(edit) {
  const starts = [];
  let count = 0;
  for (const shot of edit.shots) {
    starts.push(count);
    count += shot.frames;
  }
  return { starts, count };
}

// ---- Easing -----------------------------------------------------------------
// Quintic smootherstep: zero velocity and acceleration at both ends.
const smoother = (x) => x * x * x * (x * (6 * x - 15) + 10);
const clamp01 = (x) => Math.min(1, Math.max(0, x));

// ---- The frame loop ---------------------------------------------------------
// One requestAnimationFrame loop per page. Animations (a camera move, playback)
// register a step; anything that changes the picture asks for a redraw. The
// loop sleeps when neither is pending.
function frameLoop(draw) {
  const steps = new Set();
  let pending = 0,
    dirty = false;
  // At most one frame is ever queued. Steps and draws that ask for a redraw
  // reuse it; rescheduling unconditionally here doubled the queued frames
  // every frame of an animation.
  function frame(now) {
    pending = 0;
    for (const step of [...steps]) if (step(now) === false) steps.delete(step);
    if (dirty || steps.size) {
      dirty = false;
      draw(now);
    }
    if (steps.size) wake();
  }
  const wake = () => {
    if (!pending) pending = requestAnimationFrame(frame);
  };
  return {
    redraw() {
      dirty = true;
      wake();
    },
    // A step returns false when it is finished.
    animate(step) {
      steps.add(step);
      wake();
      return () => steps.delete(step);
    },
    stop() {
      cancelAnimationFrame(pending);
      pending = 0;
      steps.clear();
    },
  };
}

// Frame-by-frame transport over a clip of `count` frames at `fps`.
function transport(loop, count, fps, show) {
  let frame = 0,
    playing = null;
  const state = {
    get frame() {
      return frame;
    },
    get playing() {
      return !!playing;
    },
    count,
    fps,
    seek(next) {
      frame = Math.max(0, Math.min(count - 1, next));
      if (playing) playing.start = performance.now() - (frame * 1000) / fps;
      show(frame);
    },
    play(loopAround = false) {
      if (playing) return;
      if (!loopAround && frame === count - 1) frame = 0;
      const run = { start: performance.now() - (frame * 1000) / fps };
      playing = run;
      loop.animate((now) => {
        if (playing !== run) return false;
        let next = Math.floor(((now - run.start) * fps) / 1000);
        if (loopAround) next %= count;
        else if (next >= count - 1) {
          next = count - 1;
          playing = null;
        }
        if (next !== frame || !playing) {
          frame = next;
          show(frame);
        }
        return playing === run;
      });
      show(frame);
    },
    pause() {
      playing = null;
      show(frame);
    },
    toggle(loopAround) {
      playing ? state.pause() : state.play(loopAround);
    },
  };
  return state;
}

// A page's preview controls: `#t=<seconds>` opens there and `&pause` holds.
// Space plays, the arrows step (Shift: one second) and Home rewinds.
// `ignore(event)` skips keys typed into a field; `extra(event)` adds keys.
function previewTransport(count, fps, params, { ignore = () => false, extra = () => {} } = {}) {
  const loop = frameLoop(() => {});
  const clip = transport(loop, count, fps, () => {});
  clip.seek(params.has("t") ? Math.round(Number(params.get("t")) * fps) : 0);
  if (!params.has("pause")) clip.play(true);
  addEventListener("keydown", (e) => {
    if (ignore(e)) return;
    if (e.code === "Space") {
      clip.toggle(true);
      e.preventDefault();
    }
    if (e.code === "ArrowRight") clip.seek(clip.frame + (e.shiftKey ? fps : 1));
    if (e.code === "ArrowLeft") clip.seek(clip.frame - (e.shiftKey ? fps : 1));
    if (e.code === "Home") clip.seek(0);
    extra(e);
  });
  return { loop, clip };
}

// The export protocol: tools/activity/export.mjs waits for window.circuitClip
// and calls render(frame) for each frame, then reads `canvas`.
function publishClip(clip) {
  window.circuitClip = clip;
}

// The mode a film shows at t from its `mode` keys: { name, from, mix }. A
// mode key with `dissolve` (seconds) blends from the previous mode, and
// `from` is set only while it does.
function filmModeAt(keys, t, initial = "stack") {
  const modeKeys = keys.filter((k) => "mode" in k);
  const i = modeKeys.findLastIndex((k) => k.t <= t);
  const key = modeKeys[i],
    name = key?.mode ?? initial;
  const from = i > 0 ? modeKeys[i - 1].mode : initial;
  // The first mode key opens on its mode: there is nothing to dissolve from.
  if (i > 0 && key.dissolve > 0 && t < key.t + key.dissolve && from !== name)
    return { name, from, mix: smoother(Math.min(1, Math.max(0, (t - key.t) / key.dissolve))) };
  return { name, mix: 1 };
}

// A lineup shot (lineup.js): a row or turntable and an optional two-chip
// comparison. Checked here so a bad shot fails at build time.
//   chips    [{ id, name, bundle, color, fps, die: [w, h] µm (simulated size),
//            redact: ["name", "stats", "fps"], view }]
//   layout   "row" | "ring" (default)
//   ring     keys: LINEUP_RING_KEYS in shot-keys.js
//   views    { chipId: keys: LINEUP_VIEW_KEYS in shot-keys.js }
//   compare  { chips: [from, to], highlight: "auto" | [subsystem ids] }
function resolveLineupShot(defaults, shot, bundles = Infinity) {
  if (shot.kind !== "lineup") throw Error("Not a lineup shot");
  const edit = { ...STACK_RENDER_DEFAULTS, ...defaults, ...shot };
  for (const key of ["width", "height", "fps"])
    if (!Number.isSafeInteger(edit[key]) || edit[key] <= 0) throw Error("Invalid shot " + key);
  if (!Number.isFinite(edit.duration) || Math.round(edit.duration * edit.fps) < 1)
    throw Error("Invalid shot duration");
  if (!Array.isArray(edit.chips) || !edit.chips.length) throw Error("A lineup needs chips");
  edit.layout ??= "ring";
  if (!["ring", "row"].includes(edit.layout)) throw Error("Lineup layout must be ring or row");
  const ids = new Set();
  const keyList = (list, where, table) => {
    if (!Array.isArray(list)) throw Error(where + " keys must be a list");
    list.forEach((k, i) => {
      if (!Number.isFinite(k.t) || (i && k.t < list[i - 1].t))
        throw Error(where + " keys need increasing t");
      checkShotKey(table, k, where + " key at " + k.t + " s:");
    });
    return list;
  };
  edit.chips = edit.chips.map((chip) => {
    if (typeof chip.id !== "string" || !chip.id || ids.has(chip.id))
      throw Error("Lineup chip ids must be unique strings");
    ids.add(chip.id);
    if (!Number.isSafeInteger(chip.bundle) || chip.bundle < 0 || chip.bundle >= bundles)
      throw Error("Chip " + chip.id + " names a missing bundle");
    const redact = chip.redact ?? [];
    if (!redact.every((f) => ["name", "stats", "fps"].includes(f)))
      throw Error("Chip " + chip.id + " redacts name, stats or fps");
    if ("fps" in chip && !(Number.isFinite(chip.fps) && chip.fps > 0))
      throw Error("Chip " + chip.id + " fps must be positive");
    if ("note" in chip && typeof chip.note !== "string")
      throw Error("Chip " + chip.id + " note is text");
    if (
      "die" in chip &&
      !(
        Array.isArray(chip.die) &&
        chip.die.length === 2 &&
        chip.die.every((v) => Number.isFinite(v) && v > 0)
      )
    )
      throw Error("Chip " + chip.id + " die is [width, height] in µm");
    const view = {
      mode: "die",
      ...Object.fromEntries(
        ["azimuth", "elevation", "distance"].map((name) => [
          name,
          keyDefault(LINEUP_VIEW_KEYS, name),
        ]),
      ),
      ...chip.view,
    };
    checkShotKey(LINEUP_VIEW_KEYS, view, "Chip " + chip.id + " view:");
    if (
      "color" in chip &&
      !(
        typeof chip.color === "string" ||
        (Array.isArray(chip.color) &&
          chip.color.length === 3 &&
          chip.color.every((v) => v >= 0 && v <= 1))
      )
    )
      throw Error("Chip " + chip.id + " color is a CSS colour or [r, g, b] in 0–1");
    return { name: chip.id, ...chip, redact, view };
  });
  edit.ring = keyList(edit.ring ?? [], "Ring", LINEUP_RING_KEYS);
  edit.views = Object.fromEntries(
    Object.entries(edit.views ?? {}).map(([id, list]) => {
      if (!ids.has(id)) throw Error("Views name unknown chip " + id);
      return [id, keyList(list, "Chip " + id, LINEUP_VIEW_KEYS)];
    }),
  );
  if (edit.compare) {
    const { chips, highlight = "auto" } = edit.compare;
    if (
      !Array.isArray(chips) ||
      chips.length !== 2 ||
      chips[0] === chips[1] ||
      !chips.every((id) => ids.has(id))
    )
      throw Error("A comparison names two different chips of the lineup");
    const known = new Set(SUBSYSTEMS.groups.map((g) => g.id));
    if (
      highlight !== "auto" &&
      !(Array.isArray(highlight) && highlight.length && highlight.every((id) => known.has(id)))
    )
      throw Error('Comparison highlight is "auto" or a list of subsystem ids');
    edit.compare = { chips, highlight };
  }
  return edit;
}
