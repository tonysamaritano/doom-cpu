"use strict";

// The one table of how the routed stack is placed and finished in the scene.
//
// World space: x runs with DEF x, z against DEF y, both centred on the die,
// and y is height in microns above the substrate. Above metal1, heights are
// exaggerated by `scale` (the film's "spacing", the viewer's "layer height"):
// a layer keeps its thickness and the mid-plane of every layer moves up.
// Each layer also carries its via cut and the art-directed finish of the
// micrograph material. Nothing here names a design; every value comes from the
// technology LEF or from a per-layer rule.

// Micrograph finishes: base colour, thin-film thickness in nm, reflectance.
// Routing layers cycle through PALETTE and thicken their film with height.
const MICROGRAPH = {
  palette: [0xc6a482, 0xd6bd9f, 0xb8a7b6, 0xc9c1aa, 0xc2ae96, 0xb9c0c1, 0xd4c7b1],
  signal: { reflectance: 0.63 },
  power: { color: 0xcab798, reflectance: 0.68 },
  via: { color: 0xb6abb2, film: 55, reflectance: 0.8 },
  pin: { color: 0xfdf2c5, film: 0, reflectance: 0.88 },
  cell: {
    color: 0x807085,
    filler: 0x49404d,
    film: 318,
    reflectance: 0.09,
    height: 0.48,
    fillerHeight: 0.2,
  },
  die: { color: 0x38303e, film: 345, reflectance: 0.045, top: -0.25, depth: 1.3 },
};
// Cut sizes when a technology LEF has no CUT layer widths.
const DEFAULT_CUT = 0.07;
// Instance kinds shared by every wire-like pass. Materials read them to pick a
// finish; activity reads owners, never kinds.
const KIND = { signal: 0, power: 1, fill: 2, cellMetal: 3, via: 4, powerVia: 5, pin: 6 };

function layerStack(layout) {
  const [x0, y0, x1, y1] = layout.die;
  const centerX = (x0 + x1) / 2,
    centerY = (y0 + y1) / 2;
  const H1 = layout.layers[1].height;
  const routing = layout.layers.map(
    (layer, id) =>
      layer && {
        id,
        name: layer.name,
        height: layer.height,
        thickness: layer.thickness,
        estimated: layer.estimated,
        cut: layout.cuts?.[id] ?? DEFAULT_CUT,
        color: MICROGRAPH.palette[(id - 1) % MICROGRAPH.palette.length],
        film: 414 + 6 * id,
      },
  );
  const liftY = (y, scale = 1) => (y <= H1 ? y : H1 + (y - H1) * scale);
  return {
    layers: routing,
    H1,
    centerX,
    centerY,
    size: Math.max(x1 - x0, y1 - y0),
    top: Math.max(...routing.filter(Boolean).map((l) => l.height + l.thickness)),
    liftY,
    // A layer's slab in the scene: centre height and drawn thickness.
    slab: (id, scale = 1, gain = 1) => {
      const { height, thickness } = layout.layers[id];
      return { centre: liftY(height + thickness / 2, scale), thickness: thickness * gain };
    },
    world: (x, y, h = 0) => [x - centerX, h, centerY - y],
    // World point back to [DEF x, DEF y, height], rounded for shot files.
    layoutPoint: ([wx, wy, wz]) => [
      +(wx + centerX).toFixed(2),
      +(centerY - wz).toFixed(2),
      +wy.toFixed(2),
    ],
  };
}
