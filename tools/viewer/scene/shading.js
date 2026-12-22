"use strict";

// Shading shared by every pass of the stack (film) look: the uniforms that a
// shot animates, and the GLSL for height exaggeration, the dielectric medium,
// the environment light and the activity tables. Each pass copies `uniforms`
// by reference, so one update reaches all of them.
function stackShading(layout, stack, look = {}, layerFilters = false) {
  const [x0, y0, x1, y1] = layout.die;
  const { centerX, centerY, H1 } = stack;
  // The dielectric reaches a little above the top metal.
  const topReal = stack.top + 0.9;

  const uniforms = {
    uScale: { value: 1 },
    uGain: { value: 1 },
    uH1: { value: H1 },
    uBoxMin: { value: new THREE.Vector3(x0 - centerX, 0, centerY - y1) },
    uBoxMax: { value: new THREE.Vector3(x1 - centerX, topReal, centerY - y0) },
    uTop: { value: topReal },
    uFog: { value: look.fog ?? 0.006 },
    uFogTop: { value: new THREE.Color(...(look.fogTop ?? [0.1, 0.13, 0.16])) },
    uFogBottom: { value: new THREE.Color(...(look.fogBottom ?? [0.012, 0.022, 0.032])) },
    uLamp: { value: new THREE.Color(...(look.lamp ?? [1.0, 0.9, 0.78])) },
    uLampDir: { value: new THREE.Vector3(...(look.lampDir ?? [0.35, 1, 0.25])).normalize() },
    uCopper: { value: new THREE.Color(...(look.copper ?? [0.97, 0.58, 0.4])) },
    uTaper: { value: look.taper ?? 0.16 },
    uHeld: { value: new THREE.Color(...(look.held ?? [0.05, 0.42, 0.62])) },
    uNetGlow: { value: null },
    uCellGlow: { value: null },
    uGlowWidth: { value: 256 },
    // Per-owner stage state: visibility, lift in scene units, stage index.
    uNetAux: { value: null },
    uCellAux: { value: null },
    uNeutral: { value: new THREE.Vector3(1, 0, 6) },
    uStageColor: { value: Array.from({ length: 7 }, () => new THREE.Color(0, 0, 0)) },
    uTint: { value: 0 },
    // Bare-surface brightness; stage scenes lower it so emitted light reads.
    uSurface: { value: 1 },
    // Delayering: material above this real height is etched away.
    uStrip: { value: 1e3 },
  };
  const common = `
    uniform float uScale, uGain, uH1, uTop, uFog, uTaper, uGlowWidth, uStrip;
    uniform vec3 uBoxMin, uBoxMax, uFogTop, uFogBottom, uLamp, uLampDir, uCopper, uHeld;
    uniform sampler2D uNetGlow, uCellGlow, uNetAux, uCellAux;
    uniform vec3 uNeutral, uStageColor[7];
    uniform float uTint, uSurface;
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
    }
    vec3 auxOf(float owner, sampler2D table) {
      if (owner < 0.) return uNeutral;
      int i = int(owner + 0.5), w = int(uGlowWidth);
      return texelFetch(table, ivec2(i - (i / w) * w, i / w), 0).rgb;
    }
    vec3 heldColor(float stage) {
      int s = int(stage + 0.5);
      vec3 c = uStageColor[0];
      for (int k = 1; k < 7; ++k) if (k == s) c = uStageColor[k];
      return mix(uHeld, c, uTint);
    }`;
  const finish = "gl_FragColor = vec4(color, 1.);\n#include <colorspace_fragment>";
  const routeFilter = layerFilters
    ? `
    attribute vec2 tag;
    uniform float uRouteLayers[16], uRouteKinds[${Object.keys(KIND).length}];
    bool visibleRoute() {
      int layer = int(tag.x + 0.5), kind = int(tag.y + 0.5);
      bool via = kind == ${KIND.via} || kind == ${KIND.powerVia};
      float lower = 0., upper = 0., shown = 0.;
      for (int i = 0; i < 16; ++i) {
        if (i == layer) lower = uRouteLayers[i];
        if (i == layer + 1) upper = uRouteLayers[i];
      }
      for (int i = 0; i < ${Object.keys(KIND).length}; ++i) if (i == kind) shown = uRouteKinds[i];
      return lower * shown > 0.5 && (!via || upper > 0.5);
    }`
    : "";
  if (layerFilters) {
    uniforms.uRouteLayers = { value: Array(16).fill(1) };
    uniforms.uRouteKinds = { value: Object.keys(KIND).map(() => 1) };
  }
  return { uniforms, common, finish, topReal, routeFilter };
}

// The activity tables: one RGBA float texel per owner, 256 owners per row.
function ownerTable(count) {
  const width = 256,
    height = Math.max(1, Math.ceil(count / width));
  const texture = new THREE.DataTexture(
    new Float32Array(width * height * 4),
    width,
    height,
    THREE.RGBAFormat,
    THREE.FloatType,
  );
  texture.needsUpdate = true;
  return texture;
}
