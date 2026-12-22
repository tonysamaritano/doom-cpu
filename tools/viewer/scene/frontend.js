"use strict";

// What a cross-section and a delayered plan view of a 45 nm cell show:
// silicided diffusion islands set in shallow-trench oxide, polysilicon gates
// about 100 nm tall with nitride spacers, and tapered tungsten plugs from the
// source, drain and gate pads up to metal1. The library abstract has no
// front-end layers, so this is inferred from each cell's real metal1: a
// vertical metal1 run over a diffusion band lands on contacts, a pin pad
// between the bands lands on a gate contact, and gates sit between
// neighbouring contact columns at the 0.19 µm contacted pitch.
function representativeFrontEnd(rects, width) {
  const ROW = 1.4,
    RAIL = 0.1,
    GATE = 0.05;
  const NBAND = [0.12, 0.48],
    PBAND = [0.86, 1.28];
  const columns = [],
    contacts = [],
    pads = [];
  for (const [rx0, ry0, rx1, ry1] of rects) {
    if (ry1 <= RAIL || ry0 >= ROW - RAIL || ry1 - ry0 < rx1 - rx0) continue;
    const cx = (rx0 + rx1) / 2;
    let landed = false;
    for (const [b0, b1] of [NBAND, PBAND]) {
      const lo = Math.max(ry0 + 0.04, b0 + 0.04),
        hi = Math.min(ry1 - 0.04, b1 - 0.04);
      if (hi < lo) continue;
      landed = true;
      const n = 1 + Math.floor((hi - lo) / 0.14);
      for (let i = 0; i < n; ++i)
        contacts.push([cx, n === 1 ? (lo + hi) / 2 : lo + ((hi - lo) * i) / (n - 1), false]);
      if (!columns.some((x) => Math.abs(x - cx) < 0.05)) columns.push(cx);
    }
    const cy = (ry0 + ry1) / 2;
    if (!landed && cy > NBAND[1] && cy < PBAND[0]) pads.push([cx, cy]);
  }
  columns.sort((p, q) => p - q);
  const gates = [];
  for (let i = 0; i + 1 < columns.length; ++i) {
    const gap = columns[i + 1] - columns[i];
    if (gap < 0.13) continue;
    const n = Math.max(1, Math.round(gap / 0.19) - 1);
    for (let k = 1; k <= n; ++k) gates.push(columns[i] + (gap * k) / (n + 1));
  }
  const poly = gates.map((g) => [g - GATE / 2, 0.07, g + GATE / 2, ROW - 0.07]);
  for (const [px, py] of pads) {
    if (!gates.length) continue;
    const g = gates.reduce((best, x) => (Math.abs(x - px) < Math.abs(best - px) ? x : best));
    poly.push([Math.min(g, px) - 0.045, py - 0.045, Math.max(g, px) + 0.045, py + 0.045, 0.012]);
    contacts.push([px, py, true]);
  }
  const diffusion = columns.length
    ? [NBAND, PBAND].map(([b0, b1]) => [
        Math.max(0.03, columns[0] - 0.075),
        b0,
        Math.min(width - 0.03, columns.at(-1) + 0.075),
        b1,
      ])
    : [];
  return { diffusion, poly, contacts };
}
