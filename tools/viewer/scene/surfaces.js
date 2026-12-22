"use strict";

// The manufactured finish uses real DEF/LEF placements, ports and top-metal
// artwork. SRAM and pad device surfaces illustrate the interiors of the
// abstract macros. Their pitches and optical colours are representative.
const MANUFACTURED_VERTEX = `
  varying vec2 surfaceUV;
  varying vec3 worldPoint;
  void main() {
    surfaceUV = uv;
    vec4 world = modelMatrix * vec4(position, 1.);
    worldPoint = world.xyz;
    gl_Position = projectionMatrix * viewMatrix * world;
  }`;

function manufacturedMaterial(options, fragment) {
  return new THREE.ShaderMaterial({
    vertexShader: MANUFACTURED_VERTEX,
    fragmentShader: `
      varying vec2 surfaceUV;
      varying vec3 worldPoint;
      ${fragment}
    `,
    ...options,
  });
}

function surfacePlane(width, depth, height, material) {
  const plane = new THREE.Mesh(new THREE.PlaneGeometry(width, depth), material);
  plane.rotation.x = -Math.PI / 2;
  plane.position.y = height;
  return plane;
}

function sramSurface(master) {
  const ctx = document.createElement("canvas").getContext("2d");
  ctx.canvas.width = ctx.canvas.height = 1024;
  ctx.scale(1024, 1024);
  function rect(color, x, y, width, height) {
    ctx.fillStyle = color;
    ctx.fillRect(x, y, width, height);
  }
  rect("#221b32", 0, 0, 1, 1);
  rect("#604a6c", 0.014, 0.014, 0.972, 0.972);
  rect("#34283f", 0.026, 0.026, 0.948, 0.948);

  const [, words = 1024, bits = 32] = master.match(/(\d+)x(\d+)/i) ?? [];
  const rows = Math.max(8, Math.min(256, Number(words) / 8));
  const columns = Math.max(8, Math.min(128, Number(bits) * 2));
  const cellWidth = 0.377 / columns,
    cellHeight = 0.327 / rows;
  for (const x of [0.137, 0.525]) {
    for (const y of [0.114, 0.544]) {
      rect("#80648d", x, y, 0.377, 0.327);
      for (let col = 0; col < columns; col++) {
        const bx = x + col * cellWidth;
        // Complementary bit lines flanking mirrored diffusion islands.
        rect("#b299a8", bx, y, cellWidth * 0.18, 0.327);
        rect("#4d3f63", bx + cellWidth * 0.53, y, cellWidth * 0.15, 0.327);
      }
      const islands = new Path2D();
      for (let row = 0; row < rows; row++) {
        for (let col = 0; col < columns; col++) {
          const offset = row % 2 ? 0.65 : 0.23;
          islands.rect(
            x + (col + offset) * cellWidth,
            y + (row + 0.29) * cellHeight,
            cellWidth * 0.18,
            cellHeight * 0.57,
          );
        }
      }
      ctx.fillStyle = "#60757a";
      ctx.fill(islands);
      for (let row = 0; row < rows; row++) {
        const by = y + row * cellHeight;
        rect("#463357", x, by, 0.377, cellHeight * 0.14);
        if (row % 16 === 0) rect("#be9d9c", x, by, 0.377, cellHeight * 0.55);
      }
      // Sense amplifiers and multiplexers along each bank's column edge.
      for (let col = 0; col < columns / 2; col++) {
        const bx = x + 2 * col * cellWidth;
        rect("#aa8573", bx, y + 0.332, cellWidth * 1.4, 0.045);
        rect("#d1b4a2", bx + cellWidth * 0.23, y + 0.348, cellWidth * 0.76, 0.013);
      }
    }
  }
  // Row decoder, wordline drivers, address/control strip and power straps.
  for (let row = 0; row < 96; row++) {
    const y = 0.113 + row * 0.008;
    rect(row % 6 === 0 ? "#cdb296" : "#88666d", 0.054, y, 0.071, 0.0045);
    rect("#493954", 0.063 + (row % 5) * 0.006, y, 0.012, 0.004);
  }
  for (let i = 0; i < 37; i++) {
    const x = 0.04 + i * 0.025;
    rect(i % 3 === 0 ? "#ae8a70" : "#765568", x, 0.04, 0.022, 0.048);
    rect("#dbb490", x + 0.011, 0.056, 0.005, 0.02);
  }
  for (const x of [0.127, 0.515, 0.912]) rect("#c9a587", x, 0.1, 0.004, 0.83);
  for (const y of [0.104, 0.506, 0.946]) rect("#bd967d", 0.04, y, 0.912, 0.004);
  const texture = new THREE.CanvasTexture(ctx.canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  return manufacturedMaterial(
    { uniforms: { finish: { value: texture } } },
    `
    uniform sampler2D finish;
    void main() {
      vec3 color = texture2D(finish, surfaceUV).rgb;
      vec3 eye = normalize(cameraPosition - worldPoint);
      color *= 0.88 + 0.22 * eye.y + 0.12 * sin(surfaceUV.x * 5. + eye.x);
      gl_FragColor = vec4(color, 1.);
      #include <colorspace_fragment>
    }`,
  );
}

// Draw macro rectangles using the same DEF placement transform as cell pins.
function manufacturedGeometry(model, scene) {
  const { layout, stack } = model;
  const [left, bottom, right, top] = layout.die;
  const width = right - left,
    depth = top - bottom;
  const ramMaterials = new Map();
  // Die-mode metal has no owner: the manufactured look is lit, not animated.
  const unowned = (specs) => specs.map((spec) => spec.with(6, -1));
  const { internal, bond, art, edge } = Object.fromEntries(
    Object.entries(model.macros).map(([name, specs]) => [name, unowned(specs)]),
  );
  for (const [index, [, master, , , w, h]] of layout.cells.entries()) {
    const kind = layout.macroClass.get(master);
    if (kind !== "BLOCK" || !/ram/i.test(master)) continue;
    const [a, b, c, d, ox, oy] = placementTransform(layout, index);
    // Draw the array between M1 and the top conductors so real straps and
    // signal routing still occlude it.
    if (!ramMaterials.has(master)) ramMaterials.set(master, sramSurface(master));
    const plane = surfacePlane(a ? w : h, d ? h : w, stack.H1 + 0.012, ramMaterials.get(master));
    const [x, , z] = stack.world(
      ox + (a * (a ? w : h) + c * (d ? h : w)) / 2,
      oy + (b * (a ? w : h) + d * (d ? h : w)) / 2,
    );
    plane.position.x = x;
    plane.position.z = z;
    plane.rotation.order = "YXZ";
    plane.rotation.y = Math.atan2(b, a);
    plane.scale.y = a * d - b * c;
    scene.add(plane);
  }

  for (const [specs, finish, film, reflectance] of [
    [internal, 0xb88663, 220, 0.62],
    [bond, 0xd8c9b4, 108, 0.95],
    [art, 0xf2c082, 173, 0.96],
    [edge, 0x8e785e, 173, 0.65],
  ]) {
    if (!specs.length) continue;
    const uniforms = micrographUniforms(layout, stack);
    uniforms.uLayerColor.value = uniforms.uLayerColor.value.map(() => new THREE.Color(finish));
    uniforms.uLayerFilm.value = uniforms.uLayerFilm.value.map(() => film);
    uniforms.uSignal.value = reflectance;
    scene.add(unculled(new THREE.Mesh(boxGeometry(specs), micrographMaterial(uniforms, "lines"))));
  }

  const margin = Math.min(width, depth) * 0.007;
  const rim = new THREE.Mesh(
    new THREE.BoxGeometry(width + margin, margin, depth + margin),
    new THREE.MeshBasicMaterial({ color: 0x2e2936 }),
  );
  rim.position.y = -0.25 - margin / 2;
  scene.add(rim);
  const coating = surfacePlane(
    width,
    depth,
    stack.top + 0.03,
    manufacturedMaterial(
      {
        transparent: true,
        depthWrite: false,
        uniforms: { extent: { value: new THREE.Vector2(width, depth) } },
      },
      `
    uniform vec2 extent;
    void main() {
      vec3 eye = normalize(cameraPosition - worldPoint);
      vec2 uv = surfaceUV - 0.5;
      vec2 ray = reflect(-eye, vec3(0., 1., 0.)).xz + uv * 0.7;
      float strip = exp(-4.2 * abs(dot(ray, vec2(0.74, 0.68)) + 0.23));
      float phase = 2.1 + uv.x * 2.2 - uv.y * 1.4 + 2.8 * eye.y;
      vec3 film = 0.46 + 0.34 * cos(phase + vec3(0., 0.95, 2.02));
      vec2 inset = (0.5 - abs(uv)) * extent;
      float edge = 1. - smoothstep(0.3, 2.5, min(inset.x, inset.y));
      float sheen = 0.035 + 0.14 * strip + 0.14 * pow(1. - max(0., eye.y), 2.);
      gl_FragColor = vec4(film + 0.15 * strip + 0.25 * edge, sheen + edge * 0.25);
      #include <colorspace_fragment>
    }`,
    ),
  );
  scene.add(coating);
  return () => {
    for (const material of ramMaterials.values()) material.uniforms.finish.value.dispose();
  };
}

function buildManufacturedScene(model, tables, { renderer, getScene }) {
  const base = getScene?.("silicon");
  const silicon = base?.silicon ?? buildMicrographScene(model, tables, { renderer });
  const overlays = new THREE.Group();
  const disposeTextures = manufacturedGeometry(model, overlays);
  silicon.manufactured = overlays;
  silicon.scene.add(overlays);
  // The finished die keeps the top view's optics from every angle: the lens
  // moves the camera, not the look. The micrograph's oblique treatment (path
  // attenuation through the dielectric, silvered metal, a flat oxide field)
  // hid the cells and routing in orbit. The passivation coating above stays
  // view-dependent and supplies the sheen as the die turns.
  function view(settings) {
    overlays.visible = true;
    return silicon.update({ ...settings, wafer: 1, scale: 1, ceiling: Infinity, surfaceWeight: 0 });
  }
  return {
    silicon,
    view,
    pickHeight: MICROGRAPH.cell.height / 2,
    render(camera) {
      renderer.setRenderTarget(null);
      renderer.render(silicon.scene, camera);
    },
    dispose() {
      disposeTextures();
      disposeMeshTree(overlays);
      overlays.removeFromParent();
      delete silicon.manufactured;
      if (!base) silicon.dispose();
    },
  };
}

// A 300 mm wafer in the same world coordinates as the die. This pass samples
// one mipmapped view of the routed die on a periodic grid, avoiding a draw
// call or a copy of the geometry for each exposure. Reticle dimensions, scribe
// pitch and the 3 mm process edge are illustrative.
const WAFER_DIAMETER = 300000;
const WAFER_FRAGMENT = `
  uniform sampler2D dieImage;
  uniform vec2 extent, pitch, diesPerField;
  uniform float diameter, live;
  void main() {
    vec2 p = worldPoint.xz;
    float radius = diameter * 0.5;
    float r = length(p);
    float edgeAA = fwidth(r);
    float notch = length((p - vec2(0., radius + 500.)) * vec2(0.9, 1.5));
    float border = max(r - radius, 1300. - notch);
    float coverage = 1. - smoothstep(-edgeAA, edgeAA, border);
    if (coverage <= 0.) discard;

    vec2 cell = p / pitch + 0.5;
    vec2 id = floor(cell);
    vec2 uv = (fract(cell) - 0.5) * pitch / extent + 0.5;
    vec2 footprint = fwidth(p / extent);
    vec2 inset = 0.5 - abs(uv - 0.5);
    vec2 fill = smoothstep(-0.5 * footprint, 0.5 * footprint, inset);
    float patterned = fill.x * fill.y * (1. - smoothstep(radius - 3250., radius - 2750., r));
    // Texture gradients come from continuous coordinates across scribe
    // lanes. Sampling across a tile boundary would overestimate the mip.
    vec2 imageUV = vec2(uv.x, 1. - uv.y);
    vec2 continuous = vec2(p.x, -p.y) / extent;
    vec3 die = textureGrad(dieImage, imageUV, dFdx(continuous), dFdy(continuous)).rgb;

    vec2 field = cell / diesPerField;
    vec2 fieldEdge = min(fract(field), 1. - fract(field));
    vec2 fieldAA = fwidth(field);
    vec2 seam = 1. - smoothstep(vec2(0.0), max(fieldAA, vec2(0.002)), fieldEdge);
    float reticle = max(seam.x, seam.y);
    vec2 wafer = p / radius;
    float phase = dot(wafer, vec2(3.6, -2.7)) + r / radius * 2.2;
    vec3 film = 0.52 + 0.48 * cos(phase + vec3(0., 1.7, 3.6));
    float glare = exp(-3.6 * abs(wafer.x * 0.76 + wafer.y * 0.65 - 0.14));
    vec3 metal = vec3(0.055, 0.067, 0.078) + 0.23 * film + glare * 0.14;
    metal += 0.14 * exp(-abs(border + 550.) / 450.);
    float fieldFinish = 0.94 + 0.06 * sin(dot(floor(field), vec2(12.73, 47.03)));
    vec3 lane = metal * (0.55 + 0.28 * reticle);
    vec3 exposure = die * (0.87 + 1.12 * film) * fieldFinish + metal * (0.28 + 0.39 * glare);
    // Give the centre exposure the same optical finish as the live view.
    bool centre = all(equal(id, vec2(0.)));
    float local = centre ? 1. : 0.;
    vec3 light = mix(lane, mix(exposure, die, local), patterned);
    gl_FragColor = vec4(light, coverage * (1. - live * local * fill.x * fill.y));
    #include <colorspace_fragment>
  }`;

function buildWaferScene(model, tables, context) {
  const { renderer, getScene } = context;
  const manufactured = buildManufacturedScene(model, tables, context);
  const { silicon } = manufactured;
  const [x0, y0, x1, y1] = model.layout.die;
  const width = x1 - x0,
    depth = y1 - y0,
    size = model.stack.size;
  const texture = new THREE.WebGLRenderTarget(512, 512, {
    generateMipmaps: true,
    minFilter: THREE.LinearMipmapLinearFilter,
  });
  const overhead = new THREE.OrthographicCamera(
    -width / 2,
    width / 2,
    depth / 2,
    -depth / 2,
    0.01,
    size + model.stack.top + 10,
  );
  overhead.position.set(0, size + model.stack.top, 0);
  overhead.up.set(0, 0, -1);
  overhead.lookAt(0, 0, 0);
  manufactured.view({ wafer: 1 });
  // The reticle image is a static photograph. Keep current activity and
  // selection in the live scene, including when a film seeks into wafer mode.
  const { uPaintActivity } = silicon.uniforms;
  const decorations = silicon.scene.children.filter(
    (child) => child.visible && child !== silicon.content && child !== silicon.manufactured,
  );
  const previousTarget = renderer.getRenderTarget();
  const previousPaint = uPaintActivity.value;
  try {
    for (const child of decorations) child.visible = false;
    uPaintActivity.value = false;
    renderer.setRenderTarget(texture);
    renderer.render(silicon.scene, overhead);
  } finally {
    renderer.setRenderTarget(previousTarget);
    uPaintActivity.value = previousPaint;
    for (const child of decorations) child.visible = true;
  }

  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x0a1118);
  const lane = 65;
  const pitch = new THREE.Vector2(width + lane, depth + lane);
  const material = manufacturedMaterial(
    {
      transparent: true,
      depthWrite: false,
      depthTest: false,
      uniforms: {
        dieImage: { value: texture.texture },
        extent: { value: new THREE.Vector2(width, depth) },
        pitch: { value: pitch },
        diameter: { value: WAFER_DIAMETER },
        diesPerField: {
          value: new THREE.Vector2(
            Math.max(1, Math.floor(26000 / pitch.x)),
            Math.max(1, Math.floor(32000 / pitch.y)),
          ),
        },
        live: { value: 0 },
      },
    },
    WAFER_FRAGMENT,
  );
  // Composite the periodic surface over the live centre exposure. The
  // centre fades out as its screen footprint approaches die-view scale.
  const wafer = surfacePlane(WAFER_DIAMETER, WAFER_DIAMETER, 0, material);
  wafer.renderOrder = 100;
  scene.add(wafer);
  const left = new THREE.Vector3(),
    right = new THREE.Vector3();
  function liveBlend(camera) {
    left.set(-width / 2, 0, 0).project(camera);
    right.set(width / 2, 0, 0).project(camera);
    return THREE.MathUtils.smoothstep(left.distanceTo(right) / 2, 0.18, 0.6);
  }
  return {
    ...manufactured,
    isLive: (camera) => liveBlend(camera) > 0.9,
    render(camera) {
      const live = liveBlend(camera);
      material.uniforms.live.value = live;
      if (live > 0) scene.add(silicon.scene);
      try {
        renderer.setRenderTarget(null);
        renderer.render(scene, camera);
      } finally {
        if (live > 0) scene.remove(silicon.scene);
      }
    },
    dispose() {
      manufactured.dispose();
      wafer.geometry.dispose();
      material.dispose();
      texture.dispose();
    },
  };
}
