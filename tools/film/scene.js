"use strict";

// A cinematic, physically grounded scene of one routed die.
//
// Geometry that comes from the layout:
//   - Every routed wire, power strap and via from the DEF, at the LEF layer
//     heights and thicknesses. Cut sizes come from the via layer widths.
//   - The metal1 inside every placed standard cell (LEF PORT and OBS shapes),
//     transformed by the cell's placement orientation.
// Geometry that is representative:
//   - Diffusion, gates, spacers and tungsten contacts below metal1. The
//     library abstract has no front-end layers, so they are inferred from
//     each cell's real metal1 (see frontEnd below).
// Appearance is art-directed: damascene copper with tapered sidewalls and
// grain, a light-absorbing dielectric volume, etch-stop interfaces, and a
// silicon substrate. Vertical exaggeration and thickness gain are uniforms so
// a film can open the stack without rebuilding any geometry.
function buildSilicon(layout, look = {}) {
  const [x0, y0, x1, y1] = layout.die;
  const centerX = (x0 + x1) / 2, centerY = (y0 + y1) / 2;
  const H1 = layout.layers[1].height;
  const scene = new THREE.Scene();
  const routing = layout.layers.filter(Boolean);
  const topReal = Math.max(...routing.map(l => l.height + l.thickness)) + 0.9;

  // ---- Shared shading --------------------------------------------------------
  const uniforms = {
    uScale: { value: 1 }, uGain: { value: 1 }, uH1: { value: H1 },
    uBoxMin: { value: new THREE.Vector3(x0 - centerX, 0, centerY - y1) },
    uBoxMax: { value: new THREE.Vector3(x1 - centerX, topReal, centerY - y0) },
    uTop: { value: topReal },
    uFog: { value: look.fog ?? 0.006 },
    uFogTop: { value: new THREE.Color(...(look.fogTop ?? [0.10, 0.13, 0.16])) },
    uFogBottom: { value: new THREE.Color(...(look.fogBottom ?? [0.012, 0.022, 0.032])) },
    uLamp: { value: new THREE.Color(...(look.lamp ?? [1.0, 0.9, 0.78])) },
    uLampDir: { value: new THREE.Vector3(...(look.lampDir ?? [0.35, 1, 0.25])).normalize() },
    uCopper: { value: new THREE.Color(...(look.copper ?? [0.97, 0.58, 0.40])) },
    uTaper: { value: look.taper ?? 0.16 },
    uHeld: { value: new THREE.Color(...(look.held ?? [0.05, 0.42, 0.62])) },
    uNetGlow: { value: null }, uCellGlow: { value: null }, uGlowWidth: { value: 256 },
    // Delayering: material above this real height is etched away.
    uStrip: { value: 1e3 }
  };
  const common = `
    uniform float uScale, uGain, uH1, uTop, uFog, uTaper, uGlowWidth, uStrip;
    uniform vec3 uBoxMin, uBoxMax, uFogTop, uFogBottom, uLamp, uLampDir, uCopper, uHeld;
    uniform sampler2D uNetGlow, uCellGlow;
    float liftY(float y) { return y <= uH1 ? y : uH1 + (y - uH1) * uScale; }
    float realY(float y) { return y <= uH1 ? y : uH1 + (y - uH1) / uScale; }
    float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
    float noise(vec2 p) {
      vec2 i = floor(p), f = fract(p);
      vec2 u = f * f * (3. - 2. * f);
      return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
    }
    // Length of the camera-to-point segment inside the dielectric volume.
    float pathIn(vec3 a, vec3 b) {
      vec3 d = b - a;
      vec3 inv = 1. / mix(d, vec3(1e-6), vec3(lessThan(abs(d), vec3(1e-6))));
      vec3 t0 = (uBoxMin - a) * inv, t1 = (uBoxMax - a) * inv;
      vec3 lo = min(t0, t1), hi = max(t0, t1);
      float enter = max(max(lo.x, lo.y), max(lo.z, 0.));
      float exit = min(min(hi.x, hi.y), min(hi.z, 1.));
      // Measure in real microns: the film may exaggerate height, not material.
      return max(exit - enter, 0.) * length(d / vec3(1., max(uScale, 1.), 1.));
    }
    vec3 fogTint(float y) { return mix(uFogBottom, uFogTop, smoothstep(0., uBoxMax.y, y)); }
    // Light from the objective above, absorbed on its way down the stack.
    float daylight(float y) { return exp(-uFog * 6. * max(uBoxMax.y - y, 0.) / max(uScale, 1.)); }
    // A structured light field so metal reads as metal: a broad softbox
    // overhead, a warm band near the horizon and the glow of the medium.
    vec3 environment(vec3 r, float y) {
      float lit = daylight(y);
      vec3 base = fogTint(y) * 1.6 + vec3(0.02, 0.024, 0.03);
      float overhead = 0.6 * smoothstep(0.75, 0.98, dot(r, uLampDir)) + 0.25 * smoothstep(0.3, 0.9, r.y);
      vec2 h = normalize(r.xz + vec2(1e-4));
      float band = exp(-abs(r.y - 0.06) * 10.) * (0.35 + pow(max(dot(h, vec2(0.8, -0.6)), 0.), 4.));
      return base + uLamp * lit * (1.7 * overhead + 0.5 * band);
    }
    vec3 withMedium(vec3 surface, vec3 emission, vec3 p) {
      float T = exp(-uFog * pathIn(cameraPosition, p));
      vec3 haze = fogTint(0.5 * (clamp(cameraPosition.y, 0., uBoxMax.y) + p.y));
      // Emission scatters forward through the dielectric and carries further
      // than reflected light.
      return mix(haze, surface, T) + emission * mix(T, sqrt(T), 0.65);
    }
    // rgb: the switching burst. a: the level of a net held at one.
    vec4 glowOf(float owner, sampler2D table) {
      if (owner < 0.) return vec4(0.);
      int i = int(owner + 0.5), w = int(uGlowWidth);
      return texelFetch(table, ivec2(i - (i / w) * w, i / w), 0);
    }`;
  const finish = "gl_FragColor = vec4(color, 1.);\n#include <colorspace_fragment>";

  // ---- Copper lines ----------------------------------------------------------
  const lineVertex = `
    ${common}
    attribute vec4 box;   // world x, world z, size x, size z
    attribute vec3 slab;  // real centre height, real thickness, owner
    varying vec3 vP, vN, vL;
    varying float vOwner, vAcross;
    void main() {
      float t = slab.y * uGain;
      float inset = uTaper * t;
      vec2 half_ = 0.5 * box.zw;
      vec2 s = sign(position.xz);
      // Damascene trenches are narrower at the bottom than at the top.
      vec2 h = position.y < 0. ? max(half_ - inset, half_ * 0.55) : half_;
      vP = vec3(box.x + s.x * h.x, liftY(slab.x) + position.y * t, box.y + s.y * h.y);
      vN = abs(normal.y) > 0.5 ? normal : normalize(vec3(normal.x, inset / max(t, 1e-4), normal.z));
      vL = vec3(position.xz * box.zw, position.y * t);
      vAcross = 2. * (box.z < box.w ? position.x : position.z);
      vOwner = slab.z;
      gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
    }`;
  const metalFragment = table => `
    ${common}
    varying vec3 vP, vN, vL;
    varying float vOwner, vAcross;
    uniform float uRough;
    void main() {
      if (realY(vP.y) > uStrip) discard;
      vec3 n = normalize(vN);
      vec3 V = normalize(cameraPosition - vP);
      // Copper grains are a few hundred nanometres across.
      float grain = noise(vP.xz * 9. + vP.y * 5.) * 0.5 + noise(vP.xz * 31. - vP.y * 7.) * 0.5;
      // Line-edge roughness on the sidewalls; polish scratches on top.
      float side = 1. - abs(n.y);
      n = normalize(n + side * 0.12 * (noise(vec2(vP.x + vP.z, vP.y) * 40.) - 0.5) * vec3(1., 0., 1.));
      vec3 R = reflect(-V, n);
      float c = 1. - max(dot(n, V), 0.);
      vec3 F = uCopper + (1. - uCopper) * pow(c, 5.);
      float lit = daylight(vP.y);
      vec3 color = F * environment(R, vP.y) * (0.9 + 0.16 * grain);
      color += F * uLamp * lit * pow(max(dot(R, uLampDir), 0.), mix(120., 30., uRough)) * 2.2;
      color += uCopper * 0.06 * lit * max(n.y, 0.);
      // Held nets carry a thin filament of light along the line; a switching
      // net floods the whole line and burns hottest at its centre.
      vec4 g = glowOf(vOwner, ${table});
      float filament = exp(-vAcross * vAcross * 6.) * (0.35 + 0.65 * (1. - side));
      vec3 e = uHeld * g.a * (0.06 + 0.9 * filament) + g.rgb * (0.22 + 1.1 * filament);
      color = withMedium(color, e, vP);
      ${finish}
    }`;
  function lineMesh(specs, table) {
    const geometry = new THREE.InstancedBufferGeometry().copy(new THREE.BoxGeometry(1, 1, 1));
    const box = new Float32Array(specs.length * 4), slab = new Float32Array(specs.length * 3);
    specs.forEach((s, i) => { box.set(s.slice(0, 4), i * 4); slab.set(s.slice(4, 7), i * 3); });
    geometry.setAttribute("box", new THREE.InstancedBufferAttribute(box, 4));
    geometry.setAttribute("slab", new THREE.InstancedBufferAttribute(slab, 3));
    geometry.instanceCount = specs.length;
    const material = new THREE.ShaderMaterial({ uniforms: { ...uniforms, uRough: { value: 0.35 } },
      vertexShader: lineVertex, fragmentShader: metalFragment(table) });
    const mesh = new THREE.Mesh(geometry, material);
    mesh.frustumCulled = false;
    return mesh;
  }

  // ---- Owners ----------------------------------------------------------------
  // Each animated signal net and each cell owns one texel of glow.
  const netOwner = new Map();
  const ownedNets = [];
  layout.nets.forEach(([, special, segments], index) => {
    if (special || !segments.length) return;
    netOwner.set(index, ownedNets.length);
    ownedNets.push(index);
  });
  const glowTable = count => {
    const width = 256, height = Math.max(1, Math.ceil(count / width));
    const texture = new THREE.DataTexture(new Float32Array(width * height * 4), width, height,
      THREE.RGBAFormat, THREE.FloatType);
    texture.needsUpdate = true;
    return texture;
  };
  uniforms.uNetGlow.value = glowTable(ownedNets.length);
  uniforms.uCellGlow.value = glowTable(layout.cells.length);

  // ---- Routed wires and power ------------------------------------------------
  const lines = [];
  const viaSpecs = [];
  const cut = [0, 0.07, 0.07, 0.07, 0.14, 0.14, 0.14, 0.4, 0.4, 0.8];
  layout.nets.forEach(([, special, segments, vias], index) => {
    const owner = netOwner.get(index) ?? -1;
    for (const [layer, ax, ay, bx, by, w] of segments) {
      const { height, thickness } = layout.layers[layer];
      lines.push([(ax + bx) / 2 - centerX, centerY - (ay + by) / 2,
        Math.abs(ax - bx) + w, Math.abs(ay - by) + w, height + thickness / 2, thickness, owner]);
    }
    for (const [layer, x, y] of vias) {
      const low = layout.layers[layer], high = layout.layers[layer + 1];
      if (!high) continue;
      viaSpecs.push([x - centerX, centerY - y, cut[layer] ?? 0.07, owner,
        low.height + low.thickness / 2, low.thickness, high.height + high.thickness / 2, high.thickness]);
    }
  });
  for (const [layer, fx0, fy0, fx1, fy1] of layout.fills || []) {
    const { height, thickness } = layout.layers[layer];
    lines.push([(fx0 + fx1) / 2 - centerX, centerY - (fy0 + fy1) / 2, fx1 - fx0, fy1 - fy0,
      height + thickness / 2, thickness, -1]);
  }
  scene.add(lineMesh(lines, "uNetGlow"));

  // ---- Vias: slightly tapered round cuts ---------------------------------------
  {
    const base = new THREE.CylinderGeometry(0.5, 0.42, 1, 12, 1, false);
    const geometry = new THREE.InstancedBufferGeometry().copy(base);
    const a = new Float32Array(viaSpecs.length * 4), b = new Float32Array(viaSpecs.length * 4);
    viaSpecs.forEach((s, i) => { a.set(s.slice(0, 4), i * 4); b.set(s.slice(4, 8), i * 4); });
    geometry.setAttribute("cut", new THREE.InstancedBufferAttribute(a, 4));
    geometry.setAttribute("span", new THREE.InstancedBufferAttribute(b, 4));
    geometry.instanceCount = viaSpecs.length;
    const vertexShader = `
      ${common}
      attribute vec4 cut, span;
      varying vec3 vP, vN, vL;
      varying float vOwner, vAcross;
      void main() {
        float bottom = liftY(span.x) + 0.5 * span.y * uGain - 0.02;
        float top = liftY(span.z) - 0.5 * span.w * uGain + 0.02;
        vP = vec3(cut.x + position.x * cut.z, mix(bottom, top, position.y + 0.5), cut.y + position.z * cut.z);
        vN = normal;
        vL = vec3(position.xz * cut.z, 0.);
        vAcross = 0.8;
        vOwner = cut.w;
        gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
      }`;
    const via = new THREE.Mesh(geometry, new THREE.ShaderMaterial({
      uniforms: { ...uniforms, uRough: { value: 0.6 } }, vertexShader, fragmentShader: metalFragment("uNetGlow") }));
    via.frustumCulled = false;
    scene.add(via);
  }

  // ---- Standard cells: metal1 from the library, representative FEOL below ----
  const axes = { N: [1, 0, 0, 1], S: [-1, 0, 0, -1], FN: [-1, 0, 0, 1], FS: [1, 0, 0, -1],
    W: [0, 1, -1, 0], E: [0, -1, 1, 0], FW: [0, -1, -1, 0], FE: [0, 1, 1, 0] };
  // Split rectilinear polygons into horizontal bands of rectangles.
  function rectangles(coords) {
    if (coords.length === 4) return [coords];
    const points = [];
    for (let i = 0; i < coords.length; i += 2) points.push([coords[i], coords[i + 1]]);
    const ys = [...new Set(points.map(p => p[1]))].sort((a, b) => a - b);
    const out = [];
    for (let k = 0; k + 1 < ys.length; ++k) {
      const mid = (ys[k] + ys[k + 1]) / 2, xs = [];
      for (let i = 0; i < points.length; ++i) {
        const [ax, ay] = points[i], [bx, by] = points[(i + 1) % points.length];
        if (ax === bx && (ay - mid) * (by - mid) < 0) xs.push(ax);
      }
      xs.sort((a, b) => a - b);
      for (let i = 0; i + 1 < xs.length; i += 2) out.push([xs[i], ys[k], xs[i + 1], ys[k + 1]]);
    }
    return out;
  }
  const metal1 = layout.layers[1];
  const cellShapes = new Map();
  for (const [master, shapes] of layout.cellArtwork) {
    cellShapes.set(master, shapes.filter(s => s.layer === metal1.name).flatMap(s => rectangles(s.coords)));
  }
  // Front-end dimensions in microns (FreePDK45 scale): a 1.4 µm row, rails,
  // diffusion bands, 50 nm gates 100 nm tall, 65 nm contacts.
  const ROW = 1.4, RAIL = 0.1, NBAND = [0.12, 0.48], PBAND = [0.86, 1.28];
  const STI = 0.012, SURFACE = 0.025, GATE = 0.05, GATE_TOP = 0.125, SPACER = 0.03, CONTACT = 0.065;
  const frontEnds = new Map(), diffusionSpecs = [], polySpecs = [], plugSpecs = [];
  const cellLines = [], feol = [];
  layout.cells.forEach(([, master, x, y, w, h], index) => {
    const [a, b, c, d] = axes[layout.orientations[index]] || axes.N;
    const ox = x + (a < 0 || c < 0 ? w : 0), oy = y + (b < 0 || d < 0 ? h : 0);
    for (const [px0, py0, px1, py1] of cellShapes.get(master) || []) {
      const ax = ox + a * px0 + c * py0, ay = oy + b * px0 + d * py0;
      const bx = ox + a * px1 + c * py1, by = oy + b * px1 + d * py1;
      cellLines.push([(ax + bx) / 2 - centerX, centerY - (ay + by) / 2, Math.abs(bx - ax), Math.abs(by - ay),
        metal1.height + metal1.thickness / 2, metal1.thickness, index]);
    }
    const filler = /^(FILLCELL|TAPCELL|ANTENNA)/.test(master);
    feol.push([x + w / 2 - centerX, centerY - (y + h / 2), w, h, d < 0 ? 1 : 0, filler ? 1 : 0, index, Math.round(w / 0.19)]);
    if (filler) return;
    if (!frontEnds.has(master)) frontEnds.set(master, frontEnd(cellShapes.get(master) || [], w));
    const fe = frontEnds.get(master);
    const place = ([u0, v0, u1, v1]) => {
      const ax = ox + a * u0 + c * v0, ay = oy + b * u0 + d * v0;
      const bx = ox + a * u1 + c * v1, by = oy + b * u1 + d * v1;
      return [(ax + bx) / 2 - centerX, centerY - (ay + by) / 2, Math.abs(bx - ax), Math.abs(by - ay)];
    };
    for (const r of fe.diffusion) diffusionSpecs.push([...place(r), 0, SURFACE, index, 0]);
    for (const r of fe.poly) polySpecs.push([...place(r), SURFACE, GATE_TOP, index, r[4] ?? SPACER]);
    for (const [u, v, top] of fe.contacts) {
      const [px, pz] = place([u, v, u, v]);
      plugSpecs.push([px, pz, CONTACT, index, top ? GATE_TOP : SURFACE, H1 + 0.01]);
    }
  });
  scene.add(lineMesh(cellLines, "uCellGlow"));

  // ---- Front end ---------------------------------------------------------------
  // What a cross-section and a delayered plan view of a 45 nm cell show:
  // silicided diffusion islands set in shallow-trench oxide, polysilicon gates
  // about 100 nm tall with nitride spacers, and tapered tungsten plugs from the
  // source, drain and gate pads up to metal1. The library abstract has no
  // front-end layers, so this is inferred from each cell's real metal1: a
  // vertical metal1 run over a diffusion band lands on contacts, a pin pad
  // between the bands lands on a gate contact, and gates sit between
  // neighbouring contact columns at the 0.19 µm contacted pitch.
  function frontEnd(rects, width) {
    const columns = [], contacts = [], pads = [];
    for (const [rx0, ry0, rx1, ry1] of rects) {
      if (ry1 <= RAIL || ry0 >= ROW - RAIL || ry1 - ry0 < rx1 - rx0) continue;
      const cx = (rx0 + rx1) / 2;
      let landed = false;
      for (const [b0, b1] of [NBAND, PBAND]) {
        const lo = Math.max(ry0 + 0.04, b0 + 0.04), hi = Math.min(ry1 - 0.04, b1 - 0.04);
        if (hi < lo) continue;
        landed = true;
        const n = 1 + Math.floor((hi - lo) / 0.14);
        for (let i = 0; i < n; ++i) contacts.push([cx, n === 1 ? (lo + hi) / 2 : lo + (hi - lo) * i / (n - 1), false]);
        if (!columns.some(x => Math.abs(x - cx) < 0.05)) columns.push(cx);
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
      for (let k = 1; k <= n; ++k) gates.push(columns[i] + gap * k / (n + 1));
    }
    const poly = gates.map(g => [g - GATE / 2, 0.07, g + GATE / 2, ROW - 0.07]);
    for (const [px, py] of pads) {
      if (!gates.length) continue;
      const g = gates.reduce((best, x) => Math.abs(x - px) < Math.abs(best - px) ? x : best);
      poly.push([Math.min(g, px) - 0.045, py - 0.045, Math.max(g, px) + 0.045, py + 0.045, 0.012]);
      contacts.push([px, py, true]);
    }
    const diffusion = columns.length ? [NBAND, PBAND].map(([b0, b1]) =>
      [Math.max(0.03, columns[0] - 0.075), b0, Math.min(width - 0.03, columns.at(-1) + 0.075), b1]) : [];
    return { diffusion, poly, contacts };
  }

  // Boxes with an optional flare at the base: diffusion and gates with spacers.
  const frontVertex = `
    ${common}
    attribute vec4 box;   // world x, world z, size x, size z
    attribute vec4 slab;  // bottom, top, owner cell, spacer width
    varying vec3 vP, vN;
    varying float vOwner, vSide;
    void main() {
      vec2 half_ = 0.5 * box.zw;
      vec2 s = sign(position.xz);
      // Spacers flare across the gate's short axis.
      vec2 across = box.z < box.w ? vec2(1., 0.) : vec2(0., 1.);
      vec2 h = half_ + (position.y < 0. ? slab.w * across : vec2(0.));
      float t = slab.y - slab.x;
      vP = vec3(box.x + s.x * h.x, mix(slab.x, slab.y, position.y + 0.5), box.y + s.y * h.y);
      vec2 tilt = across * slab.w / max(t, 1e-4);
      vN = abs(normal.y) > 0.5 ? normal : normalize(vec3(normal.x, dot(abs(normal.xz), tilt), normal.z));
      vSide = abs(normal.y) > 0.5 ? 0. : 1.;
      vOwner = slab.z;
      gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
    }`;
  const frontFragment = `
    ${common}
    uniform vec3 uTopColor, uSideColor;
    uniform float uMetal, uGlowK, uGrain;
    varying vec3 vP, vN;
    varying float vOwner, vSide;
    void main() {
      vec3 n = normalize(vN), V = normalize(cameraPosition - vP);
      float side = clamp(vSide, 0., 1.);
      float grain = noise(vP.xz * uGrain + vP.y * 40.) * 0.6 + noise(vP.xz * uGrain * 3.1) * 0.4;
      vec3 albedo = mix(uTopColor, uSideColor, side) * (0.85 + 0.3 * grain);
      vec3 R = reflect(-V, n);
      float lit = daylight(vP.y);
      float c = 1. - max(dot(n, V), 0.);
      vec3 F = albedo + (1. - albedo) * pow(c, 5.);
      vec3 diffuse = albedo * (0.5 + 0.5 * lit) * (0.3 + 0.7 * max(n.y, 0.));
      vec3 metal = F * environment(R, vP.y) * 0.45 + F * uLamp * lit * pow(max(dot(R, uLampDir), 0.), 60.) * 1.2;
      vec3 color = mix(diffuse, metal, uMetal * (1. - 0.6 * side));
      color += 0.04 * pow(c, 3.) * environment(R, vP.y);
      vec3 g = glowOf(vOwner, uCellGlow).rgb;
      color = withMedium(color, g * uGlowK * (1. - 0.4 * side), vP);
      ${finish}
    }`;
  function frontMesh(specs, look) {
    const geometry = new THREE.InstancedBufferGeometry().copy(new THREE.BoxGeometry(1, 1, 1));
    const a = new Float32Array(specs.length * 4), b = new Float32Array(specs.length * 4);
    specs.forEach((s, i) => { a.set(s.slice(0, 4), i * 4); b.set(s.slice(4, 8), i * 4); });
    geometry.setAttribute("box", new THREE.InstancedBufferAttribute(a, 4));
    geometry.setAttribute("slab", new THREE.InstancedBufferAttribute(b, 4));
    geometry.instanceCount = specs.length;
    const mesh = new THREE.Mesh(geometry, new THREE.ShaderMaterial({
      uniforms: { ...uniforms, uTopColor: { value: new THREE.Color(...look.top) },
        uSideColor: { value: new THREE.Color(...look.side) }, uMetal: { value: look.metal },
        uGlowK: { value: look.glow }, uGrain: { value: look.grain } },
      vertexShader: frontVertex, fragmentShader: frontFragment }));
    mesh.frustumCulled = false;
    return mesh;
  }
  // Nickel silicide on the source and drain; the trench oxide shows at the edges.
  scene.add(frontMesh(diffusionSpecs, { top: [0.12, 0.122, 0.13], side: [0.05, 0.055, 0.065], metal: 0.45,
    glow: 0.04, grain: 60 }));
  // Silicided polysilicon tops over pale silicon nitride spacers.
  scene.add(frontMesh(polySpecs, { top: [0.36, 0.28, 0.20], side: [0.16, 0.17, 0.20], metal: 0.5,
    glow: 0.55, grain: 90 }));
  // Tungsten plugs, slightly wider at the top where the contact etch opens.
  {
    const base = new THREE.CylinderGeometry(0.5, 0.38, 1, 10, 1, false);
    const geometry = new THREE.InstancedBufferGeometry().copy(base);
    const a = new Float32Array(plugSpecs.length * 4), b = new Float32Array(plugSpecs.length * 2);
    plugSpecs.forEach((s, i) => { a.set(s.slice(0, 4), i * 4); b.set(s.slice(4, 6), i * 2); });
    geometry.setAttribute("plug", new THREE.InstancedBufferAttribute(a, 4));
    geometry.setAttribute("span", new THREE.InstancedBufferAttribute(b, 2));
    geometry.instanceCount = plugSpecs.length;
    const vertexShader = `
      ${common}
      attribute vec4 plug;
      attribute vec2 span;
      varying vec3 vP, vN;
      varying float vOwner, vSide;
      void main() {
        vP = vec3(plug.x + position.x * plug.z, mix(span.x, span.y, position.y + 0.5), plug.y + position.z * plug.z);
        vN = normal;
        vSide = abs(normal.y) > 0.5 ? 0. : 1.;
        vOwner = plug.w;
        gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
      }`;
    const mesh = new THREE.Mesh(geometry, new THREE.ShaderMaterial({
      uniforms: { ...uniforms, uTopColor: { value: new THREE.Color(0.50, 0.51, 0.54) },
        uSideColor: { value: new THREE.Color(0.44, 0.45, 0.48) }, uMetal: { value: 0.9 },
        uGlowK: { value: 0.25 }, uGrain: { value: 140 } },
      vertexShader, fragmentShader: frontFragment }));
    mesh.frustumCulled = false;
    scene.add(mesh);
  }
  {
    const geometry = new THREE.InstancedBufferGeometry().copy(new THREE.BoxGeometry(1, 1, 1));
    const a = new Float32Array(feol.length * 4), b = new Float32Array(feol.length * 4);
    feol.forEach((s, i) => { a.set(s.slice(0, 4), i * 4); b.set(s.slice(4, 8), i * 4); });
    geometry.setAttribute("cell", new THREE.InstancedBufferAttribute(a, 4));
    geometry.setAttribute("meta", new THREE.InstancedBufferAttribute(b, 4));
    geometry.instanceCount = feol.length;
    const vertexShader = `
      ${common}
      attribute vec4 cell, meta;
      varying vec3 vP, vN;
      varying vec2 vUV;
      varying vec4 vMeta;
      void main() {
        vP = vec3(cell.x + position.x * cell.z, (position.y + 0.5) * ${STI.toFixed(3)}, cell.y + position.z * cell.w);
        vN = normal;
        // Macro coordinates: u along the row, v from the ground rail.
        vUV = vec2((position.x + 0.5) * cell.z, (0.5 - position.z) * cell.w);
        if (meta.x > 0.5) vUV.y = cell.w - vUV.y;
        vMeta = meta;
        gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
      }`;
    // Trench oxide over the wells: glassy, dark, and faintly showing the
    // N-well under the PMOS half of each row.
    const fragmentShader = `
      ${common}
      varying vec3 vP, vN;
      varying vec2 vUV;
      varying vec4 vMeta;
      void main() {
        float nwell = smoothstep(0.69, 0.71, vUV.y);
        vec3 color = mix(vec3(0.018, 0.022, 0.028), vec3(0.026, 0.021, 0.030), nwell);
        color *= 0.85 + 0.3 * noise(vP.xz * 25.);
        vec3 n = normalize(vN), V = normalize(cameraPosition - vP);
        float lit = daylight(vP.y);
        color *= (0.6 + 0.5 * lit) * (0.35 + 0.65 * max(n.y, 0.));
        float c = 1. - max(dot(n, V), 0.);
        color += (0.02 + 0.4 * pow(c, 5.)) * environment(reflect(-V, n), vP.y) * 0.5;
        vec3 g = glowOf(vMeta.z, uCellGlow).rgb;
        color = withMedium(color, vec3(0.), vP);
        ${finish}
      }`;
    const mesh = new THREE.Mesh(geometry, new THREE.ShaderMaterial({ uniforms, vertexShader, fragmentShader }));
    mesh.frustumCulled = false;
    scene.add(mesh);
  }

  // ---- Substrate ---------------------------------------------------------------
  const plain = (fragment, extra = {}) => new THREE.ShaderMaterial({
    uniforms, ...extra,
    vertexShader: `${common}
      varying vec3 vP, vN;
      void main() {
        vec4 p = modelMatrix * vec4(position, 1.);
        vP = p.xyz; vN = normalize(mat3(modelMatrix) * normal);
        gl_Position = projectionMatrix * viewMatrix * p;
      }`,
    fragmentShader: `${common}
      varying vec3 vP, vN;
      ${fragment}`
  });
  const W = x1 - x0, D = y1 - y0;
  const substrate = new THREE.Mesh(new THREE.BoxGeometry(W + 0.2, 6, D + 0.2), plain(`
    void main() {
      vec3 n = normalize(vN), V = normalize(cameraPosition - vP);
      float m = noise(vP.xz * 0.8) * 0.5 + noise(vP.xz * 9.) * 0.5;
      vec3 color = vec3(0.028, 0.031, 0.037) * (0.8 + 0.4 * m);
      color += 0.25 * uLamp * daylight(vP.y) * pow(max(dot(reflect(-V, n), uLampDir), 0.), 40.);
      color = withMedium(color, vec3(0.), vP);
      ${finish}
    }`));
  substrate.position.y = -3.001;
  scene.add(substrate);

  // ---- Dielectric: etch-stop interfaces and the outer surface -----------------
  const sheetMaterial = plain(`
    uniform float uAlpha;
    void main() {
      vec3 n = normalize(vN), V = normalize(cameraPosition - vP);
      if (dot(n, V) < 0.) n = -n;
      float c = 1. - abs(dot(n, V));
      float fresnel = 0.04 + 0.96 * pow(c, 5.);
      // Thin nitride and carbide films reflect with interference colour.
      float film = dot(vP.xz, vec2(0.004, 0.003)) + vP.y * 0.02 + c * 1.4;
      vec3 tint = 0.8 + 0.2 * cos(6.2831 * (film + vec3(0.0, 0.33, 0.67)));
      vec3 color = environment(reflect(-V, n), vP.y) * tint;
      color = withMedium(color, vec3(0.), vP);
      gl_FragColor = vec4(color, uAlpha * (0.25 + fresnel));
      #include <colorspace_fragment>
    }`, { transparent: true, depthWrite: false, side: THREE.DoubleSide });
  const sheets = routing.map(layer => {
    const sheet = new THREE.Mesh(new THREE.PlaneGeometry(W, D), sheetMaterial.clone());
    sheet.material.uniforms = { ...uniforms, uAlpha: { value: look.sheet ?? 0.035 } };
    sheet.rotation.x = -Math.PI / 2;
    sheet.userData.real = layer.height + layer.thickness;
    sheet.userData.thickness = layer.thickness;
    scene.add(sheet);
    return sheet;
  });
  const shell = new THREE.Mesh(new THREE.BoxGeometry(W, 1, D), sheetMaterial.clone());
  shell.material.uniforms = { ...uniforms, uAlpha: { value: look.shell ?? 0.025 } };
  shell.material.side = THREE.FrontSide;
  scene.add(shell);

  // ---- The far field: the medium itself, then darkness ------------------------
  const sky = new THREE.Mesh(new THREE.SphereGeometry(1, 32, 16), plain(`
    void main() {
      vec3 dir = normalize(vP - cameraPosition);
      vec3 far = cameraPosition + dir * 4000.;
      vec3 color = withMedium(vec3(0.004, 0.006, 0.009) + 0.012 * max(dir.y, 0.), vec3(0.), far);
      ${finish}
    }`, { side: THREE.BackSide, depthWrite: false }));
  sky.renderOrder = -1;
  sky.frustumCulled = false;
  scene.add(sky);

  const lift = y => y <= H1 ? y : H1 + (y - H1) * uniforms.uScale.value;
  function update(camera, scale, gain = 1 + (scale - 1) * 0.05, fog, strip = 1e3) {
    uniforms.uScale.value = scale;
    uniforms.uGain.value = gain;
    uniforms.uStrip.value = strip;
    if (fog !== undefined) uniforms.uFog.value = fog;
    // The dielectric goes with the metal it surrounds.
    const top = lift(Math.min(topReal, strip));
    uniforms.uBoxMax.value.y = top;
    for (const sheet of sheets) {
      const { real, thickness } = sheet.userData;
      sheet.position.y = lift(real - thickness / 2) + thickness * gain / 2 + 0.004;
      sheet.visible = real <= strip;
    }
    shell.position.y = top / 2;
    shell.scale.y = top;
    sky.position.copy(camera.position);
    sky.scale.setScalar(3000);
  }
  return { scene, uniforms, update, ownedNets, netOwner, lift, centerX, centerY, topReal,
    netGlow: uniforms.uNetGlow.value, cellGlow: uniforms.uCellGlow.value };
}
