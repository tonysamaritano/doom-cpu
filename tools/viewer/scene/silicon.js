"use strict";

// Scenes of one routed die. `sceneModel` derives the layer stack, owners and
// every pass's specs once per layout; a mode then builds a look
// over them:
//
//   stack       the film's cinematic cross-section: damascene copper with
//               tapered sidewalls and grain, a light-absorbing dielectric
//               volume, etch-stop films, a representative front end inferred
//               from each cell's metal1 (frontend.js), and the substrate.
//   micrograph  the reflected-light microscope view: thin-film colour per
//               layer, cells as blocks with their metal1 pins, and the die.
//
//   package     the wire-bonded Die view with sampled routes and lifted metal.
//
// These looks read the same owner tables, so activity and highlights carry
// across a mode change. Vertical exaggeration is a uniform in both, so a mode
// can open the stack without rebuilding geometry.

// rgb + a per owner, and per-owner aux state (visibility, lift, stage) for
// the stack look. Aux defaults to visible, unlifted, stage "other" (6).
function ownerTables(model) {
  const tables = {
    netGlow: ownerTable(model.owners.ownedNets.length),
    cellGlow: ownerTable(model.layout.cells.length),
    netAux: ownerTable(model.owners.ownedNets.length),
    cellAux: ownerTable(model.layout.cells.length),
  };
  for (const table of [tables.netAux, tables.cellAux]) {
    const texels = table.image.data;
    for (let i = 0; i < texels.length; i += 4) {
      texels[i] = 1;
      texels[i + 2] = 6;
    }
  }
  return tables;
}

// Scene-owned geometry and materials. Textures are disposed by the builder
// that created them, since several passes share the layout's owner tables.
function disposeMeshTree(root) {
  const geometries = new Set(),
    materials = new Set();
  root.traverse((object) => {
    if (object.geometry) geometries.add(object.geometry);
    if (object.material) materials.add(object.material);
  });
  for (const geometry of geometries) geometry.dispose();
  for (const material of materials) material.dispose();
}

// ---- The stack look -------------------------------------------------------------
function buildStackScene(model, tables, look = {}, { layerFilters = false } = {}) {
  const { layout, stack } = model;
  const [x0, y0, x1, y1] = layout.die;
  const shading = stackShading(layout, stack, look, layerFilters);
  const { uniforms, topReal } = shading;
  uniforms.uNetGlow.value = tables.netGlow;
  uniforms.uCellGlow.value = tables.cellGlow;
  uniforms.uNetAux.value = tables.netAux;
  uniforms.uCellAux.value = tables.cellAux;
  const scene = new THREE.Scene();

  // Routed wires, power and fill; vias; the cells' metal1.
  scene.add(copperLines(shading, boxGeometry(model.wires.lines), "uNetGlow", "uNetAux"));
  scene.add(copperVias(shading, viaGeometry(model.wires.vias)));
  if (layerFilters) scene.add(copperLines(shading, boxGeometry(model.pins), "uNetGlow", "uNetAux"));
  // Pad ring, bond pads, seal ring and silicon art: real macro metal, owned by
  // their instances so I/O and subsystem modes can light and lift them.
  const { internal, bond, art, edge } = model.macros;
  const macroLines = [...internal, ...bond, ...art, ...edge];
  if (macroLines.length)
    scene.add(copperLines(shading, boxGeometry(macroLines), "uCellGlow", "uCellAux"));
  const frontend = [
    copperLines(shading, boxGeometry(model.cells.cellLines), "uCellGlow", "uCellAux"),
  ];
  // Nickel silicide on the source and drain; the trench oxide shows at the edges.
  frontend.push(
    frontBoxes(shading, model.cells.diffusion, {
      top: [0.12, 0.122, 0.13],
      side: [0.05, 0.055, 0.065],
      metal: 0.45,
      glow: 0.04,
      grain: 60,
    }),
  );
  // Silicided polysilicon tops over pale silicon nitride spacers.
  frontend.push(
    frontBoxes(shading, model.cells.poly, {
      top: [0.36, 0.28, 0.2],
      side: [0.16, 0.17, 0.2],
      metal: 0.5,
      glow: 0.55,
      grain: 90,
    }),
  );
  frontend.push(
    tungstenPlugs(shading, model.cells.plugs),
    trenchOxide(shading, model.cells.footprints),
  );
  scene.add(...frontend);

  const W = x1 - x0,
    D = y1 - y0;
  scene.add(substrate(shading, W, D));
  // The dielectric: etch-stop interfaces and the outer surface.
  const film = dielectricFilm(shading);
  const sheets = stack.layers.filter(Boolean).map((layer) => {
    const sheet = new THREE.Mesh(new THREE.PlaneGeometry(W, D), film.clone());
    sheet.material.uniforms = { ...uniforms, uAlpha: { value: look.sheet ?? 0.035 } };
    sheet.rotation.x = -Math.PI / 2;
    sheet.userData.layer = layer.id;
    sheet.userData.real = layer.height + layer.thickness;
    sheet.userData.thickness = layer.thickness;
    scene.add(sheet);
    return sheet;
  });
  const shell = new THREE.Mesh(new THREE.BoxGeometry(W, 1, D), film.clone());
  shell.material.uniforms = { ...uniforms, uAlpha: { value: look.shell ?? 0.025 } };
  shell.material.side = THREE.FrontSide;
  scene.add(shell);
  const sky = mediumSky(shading);
  scene.add(sky);

  const lift = (y) => stack.liftY(y, uniforms.uScale.value);
  function update(camera, scale, gain = 1 + (scale - 1) * 0.05, fog, strip = 1e3, filters = {}) {
    const { layers, kinds = {}, showCells = true } = filters;
    if (layerFilters) {
      for (let id = 0; id < 16; id++)
        uniforms.uRouteLayers.value[id] = Number(layers?.has(id) ?? true);
      for (const [kind, id] of Object.entries(KIND))
        uniforms.uRouteKinds.value[id] = Number(kinds[kind] ?? true);
      for (const mesh of frontend) mesh.visible = showCells;
    }
    uniforms.uScale.value = scale;
    uniforms.uGain.value = gain;
    uniforms.uStrip.value = strip;
    if (fog !== undefined) uniforms.uFog.value = fog;
    // The dielectric goes with the metal it surrounds.
    const top = lift(Math.min(topReal, strip));
    uniforms.uBoxMax.value.y = top;
    for (const sheet of sheets) {
      const { real, thickness, layer } = sheet.userData;
      sheet.position.y = lift(real - thickness / 2) + (thickness * gain) / 2 + 0.004;
      sheet.visible = real <= strip && (!layerFilters || (layers?.has(layer) ?? true));
    }
    shell.position.y = top / 2;
    shell.scale.y = top;
    // Keep the dome between the clip planes the camera was fitted with.
    const clip = camera.userData?.clip;
    sky.position.copy(camera.position);
    sky.scale.setScalar(clip ? (clip.near + clip.far) / 2 : 3000);
  }
  const owned = scene.children.slice();
  return {
    scene,
    uniforms,
    update,
    lift,
    topReal,
    dispose() {
      for (const node of owned) disposeMeshTree(node);
    },
  };
}

// ---- The micrograph look ---------------------------------------------------------
// `view` carries the controls the app exposes: layer height, the lens blend
// (`wafer` 1 = orthographic top view), per-layer and per-kind visibility, and
// the highest layer shown.
function buildMicrographScene(model, tables, { renderer, surface } = {}) {
  const { layout, stack } = model;
  const [x0, y0, x1, y1] = layout.die;
  const width = x1 - x0,
    depth = y1 - y0;
  const uniforms = micrographUniforms(layout, stack, surface);
  uniforms.uNetGlow.value = tables.netGlow;
  uniforms.uCellGlow.value = tables.cellGlow;
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x0a1118);
  const content = new THREE.Group();
  scene.add(content);

  const { die } = MICROGRAPH;
  const body = new THREE.Mesh(
    new THREE.BoxGeometry(1, 1, 1),
    micrographMaterial(uniforms, "plain", {
      uBase: { value: new THREE.Color(die.color) },
      uFilm: { value: die.film },
      uRefl: { value: die.reflectance },
    }),
  );
  body.scale.set(width, die.depth, depth);
  body.position.y = die.top - die.depth / 2;
  content.add(body);
  const outline = [
    [x0, y0],
    [x1, y0],
    [x1, y1],
    [x0, y1],
  ].map(([x, y]) => new THREE.Vector3(...stack.world(x, y, -0.23)));
  content.add(
    new THREE.LineLoop(
      new THREE.BufferGeometry().setFromPoints(outline),
      new THREE.LineBasicMaterial({ color: 0x778795 }),
    ),
  );

  const pinArtwork = cellPinMask(layout, renderer?.capabilities.maxTextureSize ?? 4096);
  const { cell } = MICROGRAPH;
  const cellUniforms = {
    pinArtwork: { value: pinArtwork },
    extent: { value: new THREE.Vector2(width, depth) },
    showPinMetal: { value: 1 },
    uCellColor: { value: new THREE.Color(cell.color) },
    uFillerColor: { value: new THREE.Color(cell.filler) },
    uCellFilm: { value: cell.film },
    uCellRefl: { value: cell.reflectance },
    uCellHeight: { value: cell.height },
    uFillerHeight: { value: cell.fillerHeight },
  };
  const cells = new THREE.Mesh(
    instancedGeometry(new THREE.BoxGeometry(1, 1, 1), model.cells.footprints, [
      ["cell", 4],
      ["meta", 4],
    ]),
    micrographMaterial(uniforms, "cells", cellUniforms, { CELL_SURFACE: 1 }),
  );
  cells.frustumCulled = false;
  content.add(cells);

  const wires = unculled(
    new THREE.Mesh(
      boxGeometry([...model.wires.lines, ...model.pins]),
      micrographMaterial(uniforms, "lines"),
    ),
  );
  const vias = unculled(
    new THREE.Mesh(viaGeometry(model.wires.vias), micrographMaterial(uniforms, "vias")),
  );
  content.add(wires, vias);

  // The dielectric envelope gives the stack a sidewall at the die edge.
  // Attenuation through its interior is evaluated on each conductor.
  const coating = new THREE.Mesh(
    new THREE.BoxGeometry(1, 1, 1),
    new THREE.MeshBasicMaterial({
      color: 0x82768b,
      transparent: true,
      opacity: 0,
      depthWrite: false,
    }),
  );
  content.add(coating);

  const routed = new Set(model.wires.lines.map((s) => s[7]));
  for (const v of model.wires.vias) {
    routed.add(v[8]);
    routed.add(v[8] + 1);
  }
  for (const p of model.pins) routed.add(p[7]);
  function update({
    scale = 1,
    wafer = 1,
    layers = new Set(routed),
    ceiling = Infinity,
    kinds = {},
    showCells = true,
    surfaceWeight = 0,
  }) {
    uniforms.uScale.value = THREE.MathUtils.lerp(scale, 1, wafer);
    uniforms.wafer.value = wafer;
    for (let id = 0; id < 16; ++id)
      uniforms.uLayerOn.value[id] = Number(layers.has(id) && id <= ceiling);
    for (const [name, k] of Object.entries(KIND))
      uniforms.uKindOn.value[k] = Number(kinds[name] ?? true);
    cellUniforms.showPinMetal.value = Number(layers.has(1) || !routed.has(1));
    cells.visible = showCells;
    if (uniforms.surfaceWeight) uniforms.surfaceWeight.value = surfaceWeight;
    let top = 0;
    for (const id of routed) {
      if (!uniforms.uLayerOn.value[id]) continue;
      const { centre, thickness } = stack.slab(id, uniforms.uScale.value);
      top = Math.max(top, centre + thickness / 2);
    }
    const s = uniforms.uScale.value;
    uniforms.stackTop.value = top;
    uniforms.opticalDensity.value = (1 - wafer) / (s * s);
    coating.visible = top > 0 && uniforms.opticalDensity.value > 0.005;
    coating.scale.set(width, top + 0.27, depth);
    coating.position.y = (top - 0.23) / 2;
    coating.material.opacity = 0.055 * uniforms.opticalDensity.value;
    return uniforms.uScale.value;
  }
  update({});
  return {
    scene,
    content,
    uniforms,
    update,
    routed,
    cells,
    dispose() {
      pinArtwork.dispose();
      disposeMeshTree(content);
    },
  };
}
