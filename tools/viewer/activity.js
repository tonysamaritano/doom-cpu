"use strict";

// Circuit activity: one model of what every routed net does over trace ticks,
// painted into the owner tables that every scene look reads (silicon.js).
//
// A net is { index, owner, initial, toggles, values?, driver, clock, stage }.
// `toggles` are the ticks where its value changes. Binary bakes leave out
// `values` and alternate from `initial`; four-state traces list the value
// after each change.
//
// Two sources build the model:
//   doom-cpu.film-activity.v3  every routed net, with drivers, stages,
//                              readouts, retirements and occupancy (bake.mjs)
//   doom-cpu.activity.v1       selected signals of a 2D clip (compose.mjs),
//                              with its own shot timeline

const OTHER_STAGE = 6;
// Blend two RGB triples; u <= 0 returns the first unchanged.
const mixRGB = (a, b, u) => (u <= 0 ? a : [0, 1, 2].map((i) => a[i] + (b[i] - a[i]) * u));

function netValue(net, tick) {
  const list = net.toggles;
  let lo = 0,
    hi = list.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (list[mid] <= tick) lo = mid + 1;
    else hi = mid;
  }
  return {
    value: net.values ? (lo ? net.values[lo - 1] : net.initial) : net.initial ^ (lo & 1),
    changed: lo ? list[lo - 1] : null,
  };
}

function activityFromBake(bake, layout, owners) {
  if (bake.format !== "doom-cpu.film-activity.v3")
    throw Error("Unsupported activity format: " + bake.format);
  if (layout.name !== bake.design) throw Error("Activity belongs to " + bake.design);
  const clock = new Set(bake.clock);
  const stageOfNet = (index) => (clock.has(index) ? OTHER_STAGE : bake.stages.nets[index]);
  const stageOfCell = (cell) => bake.stages.cells[cell];
  const nets = bake.nets.map(([index, initial, toggles, driver]) => ({
    index,
    owner: owners.netOwner.get(index),
    initial,
    toggles,
    driver,
    clock: clock.has(index),
    stage: stageOfNet(index),
    driverStage: driver >= 0 ? stageOfCell(driver) : OTHER_STAGE,
  }));
  return {
    byIndex: new Map(nets.map((n) => [n.index, n])),
    source: bake,
    from: bake.from,
    to: bake.to,
    nets,
    stageOfNet,
    stageOfCell,
    ownerStages: owners.ownedNets.map(stageOfNet),
  };
}

// A 2D clip keeps its shots: each frame shows a subset of signals at a tick.
function activityFromClip(project, layout, owners) {
  if (project.format !== "doom-cpu.activity.v1") throw Error("Unsupported activity clip format.");
  const byName = new Map(
    layout.nets.map(([name], index) => [name.replace(/\\([\[\]])/g, "$1"), index]),
  );
  const channels = new Map(project.channels.map((c) => [c.name, c]));
  const timeline = shotTimeline(project.edit);
  if (
    !timeline.count ||
    project.edit.shots.some((s) => s.signals.some((name) => !channels.has(name)))
  )
    throw Error("Incomplete activity timeline.");
  const nets = [],
    signals = new Map();
  for (const channel of channels.values()) {
    const members = [];
    for (const bit of channel.bits) {
      const index = byName.get(bit.key);
      if (index === undefined) continue;
      const net = {
        index,
        owner: owners.netOwner.get(index),
        initial: "x",
        toggles: [],
        values: [],
        driver: -1,
        clock: false,
        stage: OTHER_STAGE,
      };
      for (const [tick, value] of channel.events) {
        const v = value[bit.offset];
        const last = net.values.length ? net.values.at(-1) : net.initial;
        if (tick <= 0 && !net.toggles.length) net.initial = v;
        else if (v !== last) {
          net.toggles.push(tick);
          net.values.push(v);
        }
      }
      nets.push(net);
      members.push(net);
    }
    signals.set(channel.name, members);
  }
  const shotAt = (frame) => {
    const i = timeline.starts.findLastIndex((start) => start <= frame);
    const shot = project.edit.shots[i];
    return { index: i, shot, tick: traceTick(shot, frame - timeline.starts[i]) };
  };
  return {
    byIndex: new Map(nets.map((n) => [n.index, n])),
    source: project,
    nets,
    signals,
    timeline,
    shotAt,
    fps: project.edit.fps,
    stageOfNet: () => OTHER_STAGE,
    stageOfCell: () => OTHER_STAGE,
  };
}

// ---- Painting -------------------------------------------------------------------
// Micrograph look: a net's paint covers its surface. One is bright, zero dim,
// unknown violet; a transition flashes gold for `flash` ticks. `only` limits
// the painted nets (a clip shot's signals). Highlighted nets paint white.
const LOGIC_COLORS = {
  1: [0.51, 1, 0.73],
  0: [0.25, 0.35, 0.4],
  x: [0.78, 0.62, 0.78],
  z: [0.78, 0.62, 0.78],
};
function paintLogic(tables, activity, tick, { only, highlight, flash = 0 } = {}) {
  const net = tables.netGlow.image.data;
  net.fill(0);
  tables.cellGlow.image.data.fill(0);
  for (const n of only ?? activity?.nets ?? []) {
    if (n.owner === undefined) continue;
    const { value, changed } = netValue(n, tick);
    const color = LOGIC_COLORS[value] ?? LOGIC_COLORS.x;
    const burst = flash && changed !== null ? Math.exp(-(tick - changed) / flash) : 0;
    for (let c = 0; c < 3; ++c)
      net[n.owner * 4 + c] = color[c] + (1.0 - color[c]) * 0.6 * burst * [1, 0.8, 0.4][c];
    net[n.owner * 4 + 3] = 1;
  }
  for (const owner of highlight ?? []) net.set([1, 1, 1, 1], owner * 4);
  tables.netGlow.needsUpdate = tables.cellGlow.needsUpdate = true;
}

// Stack look: switching light and held levels from the film palette, with the
// per-stage focus, lift, tint and wash a shot animates (circuit-activity.md).
function stackPainter(activity, tables, uniforms, edit) {
  const cellCount = tables.cellGlow.image.data.length / 4;
  const netTexels = tables.netGlow.image.data,
    cellTexels = tables.cellGlow.image.data;
  const palette = edit.palette;
  const stageColor = edit.stages.colors;
  const stageHot = stageColor.map((c) => c.map((v) => v * edit.stages.hot));
  const { nets, stageOfCell, ownerStages } = activity;
  const cells = Math.min(cellCount, activity.source.stages.cells.length);
  let auxKey = "";
  // Visibility, lift and stage index per owner, for the shaders.
  function arrange({ focus, lift, tint, surface, grid }) {
    uniforms.uTint.value = tint;
    uniforms.uSurface.value = surface;
    stageColor.forEach((c, i) => uniforms.uStageColor.value[i].setRGB(...c));
    uniforms.uNeutral.value.set(grid, lift[OTHER_STAGE], OTHER_STAGE);
    const key = focus.join() + "|" + lift.join();
    if (key === auxKey) return;
    auxKey = key;
    const fill = (texels, stageOf, count) => {
      for (let i = 0; i < count; ++i) {
        const s = stageOf(i);
        texels[i * 4] = focus[s];
        texels[i * 4 + 1] = lift[s];
        texels[i * 4 + 2] = s;
      }
    };
    fill(tables.netAux.image.data, (i) => ownerStages[i], ownerStages.length);
    fill(tables.cellAux.image.data, stageOfCell, cells);
    tables.netAux.needsUpdate = tables.cellAux.needsUpdate = true;
  }
  function paint(tick, tau, power, { focus, tint, wash }) {
    if (wash > 0) {
      for (let cell = 0; cell < cells; ++cell) {
        const s = stageOfCell(cell),
          k = wash * focus[s] * edit.stages.wash;
        for (let c = 0; c < 3; ++c) cellTexels[cell * 4 + c] = k * stageColor[s][c];
      }
    } else cellTexels.fill(0);
    for (const net of nets) {
      const list = net.toggles;
      let lo = 0,
        hi = list.length;
      while (lo < hi) {
        const mid = (lo + hi) >> 1;
        if (list[mid] <= tick) lo = mid + 1;
        else hi = mid;
      }
      const value = net.initial ^ (lo & 1);
      const flash = lo ? Math.exp(-(tick - list[lo - 1]) / tau) : 0;
      const tone = net.clock ? palette.clock : palette.signal;
      const f = focus[net.stage];
      if (net.owner !== undefined) {
        const o = net.owner * 4;
        const hot = net.clock ? tone.hot : mixRGB(tone.hot, stageHot[net.stage], tint);
        const k = wash * f * edit.stages.wash;
        for (let c = 0; c < 3; ++c)
          netTexels[o + c] = f * power * hot[c] * tone.flash * flash + k * stageColor[net.stage][c];
        netTexels[o + 3] = net.clock ? 0 : f * power * tone.level * value;
      }
      if (net.driver >= 0 && !net.clock) {
        const o = net.driver * 4,
          s = net.driverStage;
        const hot = mixRGB(palette.cell.hot, stageHot[s], tint);
        for (let c = 0; c < 3; ++c)
          cellTexels[o + c] = Math.max(
            cellTexels[o + c],
            focus[s] * power * hot[c] * palette.cell.flash * flash,
          );
      }
    }
    tables.netGlow.needsUpdate = true;
    tables.cellGlow.needsUpdate = true;
  }
  return { arrange, paint, stageColor };
}

// Reset the stack look's per-owner state to "everything visible, no light".
function clearStack(tables, uniforms) {
  for (const t of [tables.netGlow, tables.cellGlow]) {
    t.image.data.fill(0);
    t.needsUpdate = true;
  }
  for (const t of [tables.netAux, tables.cellAux]) {
    const d = t.image.data;
    for (let i = 0; i < d.length; i += 4) {
      d[i] = 1;
      d[i + 1] = 0;
      d[i + 2] = OTHER_STAGE;
    }
    t.needsUpdate = true;
  }
  uniforms.uNeutral.value.set(1, 0, OTHER_STAGE);
}
