"use strict";

// Per-instance data for every scene pass, derived once from the layout and
// the layer stack. Nothing here touches WebGL, so the arrays can be checked in
// Node. Every mode draws from these specs; modes differ in which passes they
// draw and with which material, never in how a wire becomes a box.
//
// Owners: each routed signal net and each placed cell owns one texel of the
// activity tables. Nets without an owner (power, fill) read owner -1.
function sceneOwners(layout) {
  const netOwner = new Map(),
    ownedNets = [];
  layout.nets.forEach(([, special, segments], index) => {
    if (special || !segments.length) return;
    netOwner.set(index, ownedNets.length);
    ownedNets.push(index);
  });
  return { netOwner, ownedNets };
}

// Split rectilinear polygons into horizontal bands of rectangles.
function polygonRectangles(coords) {
  if (coords.length === 4) return [coords];
  const points = [];
  for (let i = 0; i < coords.length; i += 2) points.push([coords[i], coords[i + 1]]);
  const ys = [...new Set(points.map((p) => p[1]))].sort((a, b) => a - b);
  const out = [];
  for (let k = 0; k + 1 < ys.length; ++k) {
    const mid = (ys[k] + ys[k + 1]) / 2,
      xs = [];
    for (let i = 0; i < points.length; ++i) {
      const [ax, ay] = points[i],
        [bx, by] = points[(i + 1) % points.length];
      if (ax === bx && (ay - mid) * (by - mid) < 0) xs.push(ax);
    }
    xs.sort((a, b) => a - b);
    for (let i = 0; i + 1 < xs.length; i += 2) out.push([xs[i], ys[k], xs[i + 1], ys[k + 1]]);
  }
  return out;
}

// Wire-like instances:
//   lines: [world x, world z, size x, size z, real centre, thickness, owner, layer, kind]
//   vias:  [world x, world z, cut, owner, low centre, low thickness, high centre, high thickness, layer, kind]
// A segment's box covers its centreline plus half the wire width at each end.
function wireSpecs(layout, stack, owners) {
  const { centerX, centerY } = stack;
  const lines = [],
    vias = [];
  layout.nets.forEach(([, special, segments, cuts], index) => {
    const owner = owners.netOwner.get(index) ?? -1;
    for (const [layer, ax, ay, bx, by, w] of segments) {
      const { height, thickness } = layout.layers[layer];
      lines.push([
        (ax + bx) / 2 - centerX,
        centerY - (ay + by) / 2,
        Math.abs(ax - bx) + w,
        Math.abs(ay - by) + w,
        height + thickness / 2,
        thickness,
        owner,
        layer,
        special ? KIND.power : KIND.signal,
      ]);
    }
    for (const [layer, x, y] of cuts) {
      const low = layout.layers[layer],
        high = layout.layers[layer + 1];
      if (!high) continue;
      vias.push([
        x - centerX,
        centerY - y,
        stack.layers[layer].cut,
        owner,
        low.height + low.thickness / 2,
        low.thickness,
        high.height + high.thickness / 2,
        high.thickness,
        layer,
        special ? KIND.powerVia : KIND.via,
      ]);
    }
  });
  for (const [layer, fx0, fy0, fx1, fy1] of layout.fills || []) {
    const { height, thickness } = layout.layers[layer];
    lines.push([
      (fx0 + fx1) / 2 - centerX,
      centerY - (fy0 + fy1) / 2,
      fx1 - fx0,
      fy1 - fy0,
      height + thickness / 2,
      thickness,
      -1,
      layer,
      KIND.fill,
    ]);
  }
  return { lines, vias };
}

// The cells: metal1 from the library, representative front end below, a
// trench-oxide footprint per cell, and the block each cell occupies.
//   cellLines: line specs owned by the cell
//   diffusion, poly: [world x, world z, size x, size z, bottom, top, cell, spacer]
//   plugs: [world x, world z, diameter, cell, bottom, top]
//   footprints: [world x, world z, w, h, flipped, filler, cell, contacted pitches]
function cellSpecs(layout, stack) {
  const { centerX, centerY, H1 } = stack;
  const metal1 = layout.layers[1];
  const shapes = new Map();
  for (const [master, list] of layout.cellArtwork) {
    shapes.set(
      master,
      list.filter((s) => s.layer === metal1.name).flatMap((s) => polygonRectangles(s.coords)),
    );
  }
  // Front-end dimensions in microns (FreePDK45 scale): a 1.4 µm row, rails,
  // diffusion bands, 50 nm gates 100 nm tall, 65 nm contacts.
  const SURFACE = 0.025,
    GATE_TOP = 0.125,
    SPACER = 0.03,
    CONTACT = 0.065;
  const frontEnds = new Map();
  const out = { cellLines: [], diffusion: [], poly: [], plugs: [], footprints: [] };
  layout.cells.forEach(([, master, x, y, w, h], index) => {
    const [a, b, c, d, ox, oy] = placementTransform(layout, index);
    for (const [px0, py0, px1, py1] of shapes.get(master) || []) {
      const ax = ox + a * px0 + c * py0,
        ay = oy + b * px0 + d * py0;
      const bx = ox + a * px1 + c * py1,
        by = oy + b * px1 + d * py1;
      out.cellLines.push([
        (ax + bx) / 2 - centerX,
        centerY - (ay + by) / 2,
        Math.abs(bx - ax),
        Math.abs(by - ay),
        metal1.height + metal1.thickness / 2,
        metal1.thickness,
        index,
        1,
        KIND.cellMetal,
      ]);
    }
    const filler = fillerCell(master);
    out.footprints.push([
      x + w / 2 - centerX,
      centerY - (y + h / 2),
      w,
      h,
      d < 0 ? 1 : 0,
      filler ? 1 : 0,
      index,
      Math.round(w / 0.19),
    ]);
    if (filler) return;
    if (!frontEnds.has(master))
      frontEnds.set(master, representativeFrontEnd(shapes.get(master) || [], a === 0 ? h : w));
    const fe = frontEnds.get(master);
    const place = ([u0, v0, u1, v1]) => {
      const ax = ox + a * u0 + c * v0,
        ay = oy + b * u0 + d * v0;
      const bx = ox + a * u1 + c * v1,
        by = oy + b * u1 + d * v1;
      return [
        (ax + bx) / 2 - centerX,
        centerY - (ay + by) / 2,
        Math.abs(bx - ax),
        Math.abs(by - ay),
      ];
    };
    for (const r of fe.diffusion) out.diffusion.push([...place(r), 0, SURFACE, index, 0]);
    for (const r of fe.poly) out.poly.push([...place(r), SURFACE, GATE_TOP, index, r[4] ?? SPACER]);
    for (const [u, v, top] of fe.contacts) {
      const [px, pz] = place([u, v, u, v]);
      out.plugs.push([px, pz, CONTACT, index, top ? GATE_TOP : SURFACE, H1 + 0.01]);
    }
  });
  return out;
}

// Non-core macros drawn as metal, one owner per instance (the cell index):
//   internal  pad-cell metal below the top layer (ring rails, ESD, driver)
//   bond      pad metal on the top layer (bond pads)
//   art       the silicon-art macro's top-layer shapes
//   edge      seal-ring band shapes on the top layer
// Pads draw their PORT and OBS shapes; the art and seal ring draw only their
// top-layer OBS, which is the drawn artwork (lower OBS layers are keepouts).
// Every look reads these, so the pad ring and art are present in every mode.
function macroSpecs(layout, stack) {
  const topLayer = stack.layers.findLast(Boolean);
  const out = { internal: [], bond: [], art: [], edge: [] };
  function metal(list, rect, transform, layer, index) {
    const [x1, y1, x2, y2] = rect;
    const [a, b, c, d, ox, oy] = transform;
    const [wx, , wz] = stack.world(
      ox + (a * (x1 + x2)) / 2 + (c * (y1 + y2)) / 2,
      oy + (b * (x1 + x2)) / 2 + (d * (y1 + y2)) / 2,
    );
    list.push([
      wx,
      wz,
      Math.abs(a) * (x2 - x1) + Math.abs(c) * (y2 - y1),
      Math.abs(b) * (x2 - x1) + Math.abs(d) * (y2 - y1),
      layer.height + layer.thickness * 0.51,
      layer.thickness,
      index,
      layer.id,
      KIND.signal,
    ]);
  }
  layout.cells.forEach(([, master], index) => {
    const kind = layout.macroClass.get(master);
    if (!kind || kind === "CORE") return;
    const transform = placementTransform(layout, index);
    const blocked = layout.obstructions.get(master) ?? [];
    if (kind === "PAD" || /(?:^|_)BOND(?:_|$)/.test(master)) {
      for (const { layer, coords } of [...blocked, ...(layout.cellArtwork.get(master) ?? [])]) {
        const slab = stack.layers.find((l) => l?.name === layer);
        if (!slab) continue;
        for (const rect of polygonRectangles(coords))
          metal(slab === topLayer ? out.bond : out.internal, rect, transform, slab, index);
      }
    } else if (master === "RD_SILICON_ART" || /^RD_SEALRING_/.test(master)) {
      for (const { layer, coords } of blocked)
        if (layer === topLayer.name)
          metal(
            master === "RD_SILICON_ART" ? out.art : out.edge,
            coords,
            transform,
            topLayer,
            index,
          );
    }
  });
  return out;
}

// Top-level pins: a square pad on the pin's layer, as a line spec.
function pinSpecs(layout, stack) {
  return layout.pins.map(([, x, y, layer]) => {
    const { height, thickness } = layout.layers[layer];
    return [
      x - stack.centerX,
      stack.centerY - y,
      0.45,
      0.45,
      height + thickness / 2,
      thickness + 0.01,
      -1,
      layer,
      KIND.pin,
    ];
  });
}

function sceneModel(layout) {
  const stack = layerStack(layout);
  const owners = sceneOwners(layout);
  return {
    layout,
    stack,
    owners,
    package: packageBounds(layout),
    wires: wireSpecs(layout, stack, owners),
    cells: cellSpecs(layout, stack),
    pins: pinSpecs(layout, stack),
    macros: macroSpecs(layout, stack),
  };
}
