"use strict";

// The micrograph material: an optical illustration of the exposed stack, as a
// reflected-light microscope shows it, with thin-film interference colour per
// layer. Film thicknesses are art-directed in nanometres; DEF/LEF supplies
// geometry, not optical process parameters. It draws the same instanced wire
// and via specs as the stack look, plus a block per cell and the die.
//
// Per-instance finish comes from the layer table (stack.js): the vertex stage
// looks up colour, film and reflectance by the instance's layer and kind.
// `wafer` blends the eye toward a straight-down view for the orthographic
// lens; `stackTop` and `opticalDensity` attenuate buried metal.

function micrographUniforms(layout, stack, surface) {
  const id = [...Array(16).keys()];
  const layer = (i) => stack.layers[i];
  const color = (c) => new THREE.Color(c);
  return {
    dieSize: { value: stack.size },
    wafer: { value: 1 },
    stackTop: { value: 0 },
    opticalDensity: { value: 0 },
    uScale: { value: 1 },
    uH1: { value: stack.H1 },
    uLayerColor: { value: id.map((i) => color(layer(i)?.color ?? 0)) },
    uLayerFilm: { value: id.map((i) => layer(i)?.film ?? 0) },
    // Visibility: per routing layer, and per kind (signal, power, fill, cell
    // metal, via, power via, pin; see KIND in stack.js).
    uLayerOn: { value: id.map(() => 1) },
    uKindOn: { value: Object.keys(KIND).map(() => 1) },
    uSignal: { value: MICROGRAPH.signal.reflectance },
    uPower: { value: color(MICROGRAPH.power.color) },
    uPowerRefl: { value: MICROGRAPH.power.reflectance },
    uVia: { value: color(MICROGRAPH.via.color) },
    uViaFilm: { value: MICROGRAPH.via.film },
    uViaRefl: { value: MICROGRAPH.via.reflectance },
    uPin: { value: color(MICROGRAPH.pin.color) },
    uPinFilm: { value: MICROGRAPH.pin.film },
    uPinRefl: { value: MICROGRAPH.pin.reflectance },
    uNetGlow: { value: null },
    uCellGlow: { value: null },
    uGlowWidth: { value: 256 },
    uPaintActivity: { value: true },
    ...(surface && { surfaceImage: { value: surface }, surfaceWeight: { value: 1 } }),
  };
}

const MICROGRAPH_VARYINGS = `
  varying vec3 point;
  varying vec3 face;
  varying vec3 base;
  varying float thickness, reflectance, owner;
  varying vec2 localMicrons;
  varying vec2 halfSpan;`;
const MICROGRAPH_COMMON = `
  uniform float uScale, uH1;
  uniform vec3 uLayerColor[16];
  uniform float uLayerFilm[16], uLayerOn[16], uKindOn[${Object.keys(KIND).length}];
  uniform float uSignal, uPowerRefl, uViaFilm, uViaRefl, uPinFilm, uPinRefl;
  uniform vec3 uPower, uVia, uPin;
  ${MICROGRAPH_VARYINGS}
  float liftY(float y) { return y <= uH1 ? y : uH1 + (y - uH1) * uScale; }
  float layerOn(float layer) {
    int l = int(layer + 0.5);
    float on = 0.;
    for (int k = 0; k < 16; ++k) if (k == l) on = uLayerOn[k];
    return on;
  }
  float kindOn(int kind) {
    float on = 0.;
    for (int k = 0; k < ${Object.keys(KIND).length}; ++k) if (k == kind) on = uKindOn[k];
    return on;
  }
  // Layer and kind pick the finish; a hidden instance collapses off screen.
  bool finishOf(vec2 tag) {
    int kind = int(tag.y + 0.5);
    vec3 layerColor = uLayerColor[0];
    float film = 0.;
    for (int k = 0; k < 16; ++k) if (float(k) == tag.x) { layerColor = uLayerColor[k]; film = uLayerFilm[k]; }
    base = layerColor; thickness = film; reflectance = uSignal;
    float on = layerOn(tag.x) * kindOn(kind);
    if (kind == ${KIND.power}) { base = uPower; reflectance = uPowerRefl; }
    if (kind == ${KIND.via} || kind == ${KIND.powerVia}) {
      base = uVia; thickness = uViaFilm; reflectance = uViaRefl;
      // A via shows with the layer it lands on; power vias also need power.
      on = layerOn(tag.x + 1.) * kindOn(${KIND.via}) * (kind == ${KIND.powerVia} ? kindOn(${KIND.power}) : 1.);
    }
    if (kind == ${KIND.fill}) on = layerOn(tag.x) * kindOn(${KIND.signal});
    if (kind == ${KIND.pin}) { base = uPin; thickness = uPinFilm; reflectance = uPinRefl; }
    return on > 0.5;
  }`;
const HIDDEN = "gl_Position = vec4(2., 2., 2., 1.); return;";

// Vertex programs over the spec attributes of specs.js.
const MICROGRAPH_VERTEX = {
  lines: `${MICROGRAPH_COMMON}
    attribute vec4 box;
    attribute vec3 slab;
    attribute vec2 tag;
    void main() {
      if (!finishOf(tag)) { ${HIDDEN} }
      owner = slab.z;
      point = vec3(box.x + position.x * box.z, liftY(slab.x) + position.y * slab.y, box.y + position.z * box.w);
      halfSpan = 0.5 * box.zw;
      localMicrons = position.xz * box.zw;
      face = normal;
      gl_Position = projectionMatrix * viewMatrix * vec4(point, 1.0);
    }`,
  vias: `${MICROGRAPH_COMMON}
    attribute vec4 cut, span;
    attribute vec2 tag;
    void main() {
      if (!finishOf(tag)) { ${HIDDEN} }
      owner = cut.w;
      float bottom = liftY(span.x) + 0.5 * span.y - 0.02;
      float top = liftY(span.z) - 0.5 * span.w + 0.02;
      point = vec3(cut.x + position.x * cut.z, mix(bottom, top, position.y + 0.5), cut.y + position.z * cut.z);
      halfSpan = vec2(0.5 * cut.z);
      localMicrons = position.xz * cut.z;
      face = normal;
      gl_Position = projectionMatrix * viewMatrix * vec4(point, 1.0);
    }`,
  // Cell footprints from specs.js, raised into blocks standing on the die.
  cells: `${MICROGRAPH_VARYINGS}
    uniform vec3 uCellColor, uFillerColor;
    uniform float uCellFilm, uCellRefl, uCellHeight, uFillerHeight;
    attribute vec4 cell, meta;
    void main() {
      bool filler = meta.y > 0.5;
      owner = meta.z;
      base = filler ? uFillerColor : uCellColor;
      thickness = uCellFilm; reflectance = uCellRefl;
      point = vec3(cell.x + position.x * cell.z, position.y * (filler ? uFillerHeight : uCellHeight), cell.y + position.z * cell.w);
      halfSpan = 0.5 * cell.zw;
      localMicrons = position.xz * cell.zw;
      face = normal;
      gl_Position = projectionMatrix * viewMatrix * vec4(point, 1.0);
    }`,
  // An ordinary mesh: the die body.
  plain: `${MICROGRAPH_VARYINGS}
    uniform vec3 uBase;
    uniform float uFilm, uRefl;
    void main() {
      vec4 world = modelMatrix * vec4(position, 1.0);
      point = world.xyz;
      halfSpan = 0.5 * vec2(modelMatrix[0].x, modelMatrix[2].z);
      localMicrons = position.xz * 2.0 * halfSpan;
      face = normal;
      base = uBase; thickness = uFilm; reflectance = uRefl; owner = -1.;
      gl_Position = projectionMatrix * viewMatrix * world;
    }`,
};

function micrographMaterial(uniforms, program, extra = {}, defines = {}) {
  return new THREE.ShaderMaterial({
    defines: { ...defines, ...(uniforms.surfaceImage && { DIE_SURFACE: 1 }) },
    uniforms: { ...uniforms, ...extra },
    vertexShader: MICROGRAPH_VERTEX[program],
    fragmentShader: `${MICROGRAPH_FRAGMENT}`,
  });
}

const MICROGRAPH_FRAGMENT = `
      #ifdef CELL_SURFACE
        uniform sampler2D pinArtwork;
        uniform vec2 extent;
        uniform float showPinMetal;
      #endif
      #ifdef DIE_SURFACE
        uniform sampler2D surfaceImage;
        uniform float surfaceWeight;
      #endif
      uniform float dieSize, wafer, stackTop, opticalDensity, uGlowWidth;
      uniform sampler2D uNetGlow, uCellGlow;
      uniform bool uPaintActivity;
      varying vec3 point;
      varying vec3 face;
      varying vec3 base;
      varying float thickness, reflectance, owner;
      varying vec2 localMicrons;
      varying vec2 halfSpan;
      void main() {
        vec2 uv = point.xz / dieSize;
        vec3 eye = normalize(mix(normalize(cameraPosition - point),
                                 vec3(0., 1., 0.), wafer));
        vec3 reflected = reflect(-eye, face);
        // A broad off-axis microscope illuminator and a narrower white strip.
        vec2 ray = reflected.xz + uv * 0.72;
        float field = exp(-2.4 * dot(ray, ray));
        float strip = exp(-7.0 * abs(dot(ray, vec2(0.82, 0.57)) + 0.16));
        float angle = max(dot(face, eye), 0.0);
        float filmCos = sqrt(1.0 - (1.0 - angle * angle) / (1.46 * 1.46));
        float metal = 0.;
        #ifdef CELL_SURFACE
          metal = texture2D(pinArtwork, vec2(0.5) + point.xz * vec2(1., -1.) / extent).r
                  * showPinMetal * max(face.y, 0.);
        #endif
        // Gentle variation in passivation and a warm-to-cool field across
        // the objective. Keep neighbouring metal levels optically related.
        float polish = sin(dot(point.xz, vec2(0.55, 0.23))) *
                       sin(dot(point.xz, vec2(-0.31, 0.42)));
        float filmNm = thickness + 132.0 * uv.x + 63.0 * uv.y + 57.0 * metal + 4.0 * polish
                       + 10.0 * sin(dot(uv, vec2(3.2, -4.5)));
        vec3 phase = 18.347 * filmNm * filmCos / vec3(635., 540., 455.);
        vec3 film = 0.52 + 0.48 * cos(phase);
        // Keep the fine surface grain fixed to the die and fade it below
        // pixel resolution to avoid sparkle while zooming.
        vec2 grainUV = point.xz * 4.0;
        float grain = fract(sin(dot(mod(floor(grainUV), 251.0),
                                    vec2(12.9898, 78.233))) * 43758.5453);
        vec2 footprint = fwidth(grainUV);
        float resolved = 1.0 - smoothstep(0.3, 1.0, max(footprint.x, footprint.y));
        vec2 inset = halfSpan - abs(localMicrons);
        float width = min(halfSpan.x, halfSpan.y);
        float rolled = clamp(1.0 - min(inset.x, inset.y) / max(0.001, min(0.18, width * 0.60)), 0., 1.);
        float bevel = rolled * sign(inset.x < inset.y ? localMicrons.x : -localMicrons.y);
        float glint = smoothstep(0.08, 0.86, bevel) * max(face.y, 0.);
        vec3 body = mix(base, vec3(0.92, 0.68, 0.32), metal) * (0.18 + 0.82 * film);
        vec3 lamp = mix(vec3(1.22, 1.02, 0.74), vec3(0.85, 0.96, 1.15),
                        smoothstep(-0.3, 0.45, uv.x + 0.25 * uv.y));
        vec3 light = body * (0.48 + 0.72 * field)
                   + (reflectance + 0.37 * metal) * (0.06 + 0.27 * strip) * mix(film, vec3(1.0), 0.34);
        light *= mix(0.46, 1.0, max(face.y, 0.0)) * (1.0 + 0.25 * resolved * (grain - 0.5) + 0.045 * polish);
        // Opposite trace shoulders catch and occlude the off-axis light.
        light *= 1.0 + 0.32 * reflectance * bevel;
        light += vec3(1., 0.88, 0.67) * reflectance * 0.55 * glint;
        light *= lamp;
        // Approximate reflected-light contrast loss along the path back
        // through the dielectric. Opening the stack exposes the metals.
        float pathLength = max(stackTop - point.y, 0.) / max(0.24, eye.y);
        float transmission = exp(-1.25 * opticalDensity * pathLength);
        vec3 silver = vec3(0.69, 0.65, 0.59) * (0.34 + 0.43 * field + 0.48 * strip);
        silver *= 0.46 + 0.54 * max(face.y, 0.);
        light = mix(light, silver, (1. - wafer) * reflectance);
        light = mix(vec3(0.031, 0.023, 0.044) * (0.7 + 0.3 * field), light, transmission);
        // At physical spacing the polished stack acts as one reflecting field.
        // Keep the sparse substrate, patterned cells, and upper conductors
        // distinct even when individual lines become smaller than a pixel.
        float compact = clamp(opticalDensity, 0., 1.);
        vec2 source = reflected.xz + uv * 0.82 - vec2(0.12, -0.64);
        float illumination = exp(-2.6 * dot(source, source));
        float softbox = exp(-5.0 * abs(dot(source, vec2(0.80, 0.60)) + 0.12));
        vec3 oxide = mix(vec3(0.36, 0.27, 0.17), vec3(0.19, 0.18, 0.27),
                         smoothstep(-0.48, 0.48, uv.x + uv.y * 0.32));
        vec3 fieldColor = oxide * (0.39 + 0.53 * illumination + 0.37 * softbox);
        float throughFilm = exp(-0.93 * pathLength);
        vec3 micrograph = fieldColor;
        #ifdef CELL_SURFACE
          micrograph = fieldColor * (0.37 + 0.85 * metal);
        #else
          // Buried wires modulate the background. Near the surface the same
          // metal picks up a broad, view-dependent reflection of the source.
          float conductor = smoothstep(0.16, 0.55, reflectance);
          vec3 exposed = vec3(0.86, 0.75, 0.52) * (0.36 + 0.47 * illumination + 0.62 * softbox);
          vec3 wire = mix(fieldColor * 0.25, exposed, throughFilm);
          micrograph = mix(fieldColor, wire, conductor);
        #endif
        float textureContrast = 1.0 + 0.06 * polish + 0.15 * resolved * (grain - 0.5);
        micrograph *= textureContrast * (0.35 + 0.65 * max(face.y, 0.));
        micrograph += reflectance * throughFilm * glint * vec3(0.27, 0.24, 0.20);
        light = mix(light, micrograph, compact * max(face.y, 0.));
        #ifdef DIE_SURFACE
          // The illustration supplies the optical finish. Real instanced
          // geometry still supplies local metal relief and trace highlights.
          vec3 plate = texture2D(surfaceImage, vec2(0.5) + uv * vec2(1., -1.)).rgb;
          vec3 relief = plate * (0.90 + 0.16 * reflectance + 0.14 * bevel * reflectance);
          float blend = surfaceWeight * smoothstep(0.5, 1., wafer) * max(face.y, 0.);
          light = mix(light, relief, blend);
        #endif
        // Activity and highlights paint over the finish: rgb is the paint,
        // alpha how much of it covers the surface.
        if (uPaintActivity && owner >= 0.) {
          int i = int(owner + 0.5), w = int(uGlowWidth);
          #ifdef CELL_SURFACE
            vec4 g = texelFetch(uCellGlow, ivec2(i - (i / w) * w, i / w), 0);
          #else
            vec4 g = texelFetch(uNetGlow, ivec2(i - (i / w) * w, i / w), 0);
          #endif
          light = mix(light, g.rgb, clamp(g.a, 0., 1.));
        }
        gl_FragColor = vec4(light, 1.);
        #include <colorspace_fragment>
      }`;

// Rasterize the first routing layer's cell pins once. Mipmaps integrate
// subpixel metal coverage in the overview while retaining the pin silhouettes.
function cellPinMask(layout, maxTextureSize) {
  const [left, bottom, right, top] = layout.die;
  const limit = Math.min(4096, maxTextureSize);
  const density = Math.min(32, limit / Math.max(right - left, top - bottom));
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.ceil(density * (right - left)));
  canvas.height = Math.max(1, Math.ceil(density * (top - bottom)));
  const ctx = canvas.getContext("2d", { alpha: false });
  const paths = new Map();
  for (const [master, shapes] of layout.cellArtwork) {
    const path = new Path2D();
    for (const { layer, coords } of shapes) {
      if (layer !== layout.layers[1].name) continue;
      const [x, y, x2, y2] = coords;
      if (coords.length === 4) path.rect(x, y, x2 - x, y2 - y);
      else {
        path.moveTo(x, y);
        for (let i = 2; i < coords.length; i += 2) path.lineTo(coords[i], coords[i + 1]);
        path.closePath();
      }
    }
    paths.set(master, path);
  }
  const sx = canvas.width / (right - left);
  const sy = canvas.height / (top - bottom);
  ctx.fillStyle = "white";
  layout.cells.forEach(([, master], index) => {
    const [a, b, c, d, ox, oy] = placementTransform(layout, index);
    ctx.setTransform(sx * a, -sy * b, sx * c, -sy * d, sx * (ox - left), sy * (top - oy));
    ctx.fill(paths.get(master));
  });
  return new THREE.CanvasTexture(canvas);
}
