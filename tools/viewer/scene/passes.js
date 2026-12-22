"use strict";

// Instanced passes of the stack (film) look. Each builder takes the shared
// shading from shading.js and specs from specs.js and returns one mesh. The
// micrograph material (micrograph.js) draws the same wire and via specs.

// Pack fixed-width spec rows into named instanced attributes.
function instancedGeometry(base, specs, layout) {
  const geometry = new THREE.InstancedBufferGeometry().copy(base);
  let offset = 0;
  for (const [name, size] of layout) {
    const data = new Float32Array(specs.length * size);
    specs.forEach((s, i) => data.set(s.slice(offset, offset + size), i * size));
    geometry.setAttribute(name, new THREE.InstancedBufferAttribute(data, size));
    offset += size;
  }
  geometry.instanceCount = specs.length;
  return geometry;
}
// Attribute layouts of the spec rows in specs.js.
const LINE_ATTRIBUTES = [
  ["box", 4],
  ["slab", 3],
  ["tag", 2],
];
const VIA_ATTRIBUTES = [
  ["cut", 4],
  ["span", 4],
  ["tag", 2],
];
const boxGeometry = (specs) =>
  instancedGeometry(new THREE.BoxGeometry(1, 1, 1), specs, LINE_ATTRIBUTES);
// Vias are slightly tapered round cuts.
const viaGeometry = (specs) =>
  instancedGeometry(new THREE.CylinderGeometry(0.5, 0.42, 1, 12, 1, false), specs, VIA_ATTRIBUTES);

function unculled(mesh) {
  mesh.frustumCulled = false;
  return mesh;
}

// ---- Copper lines ------------------------------------------------------------
function copperLines({ uniforms, common, finish, routeFilter }, geometry, table, aux) {
  const lineVertex = `
    ${common}${routeFilter}
    attribute vec4 box;   // world x, world z, size x, size z
    attribute vec3 slab;  // real centre height, real thickness, owner
    varying vec3 vP, vN, vL, vAux;
    varying float vOwner, vAcross;
    void main() {${
      routeFilter
        ? `
      if (!visibleRoute()) { gl_Position = vec4(2., 2., 2., 1.); return; }`
        : ""
    }
      vAux = auxOf(slab.z, ${aux});
      float t = slab.y * uGain;
      float inset = uTaper * t;
      vec2 half_ = 0.5 * box.zw;
      vec2 s = sign(position.xz);
      // Damascene trenches are narrower at the bottom than at the top.
      vec2 h = position.y < 0. ? max(half_ - inset, half_ * 0.55) : half_;
      vP = vec3(box.x + s.x * h.x, liftY(slab.x) + position.y * t + vAux.y, box.y + s.y * h.y);
      vN = abs(normal.y) > 0.5 ? normal : normalize(vec3(normal.x, inset / max(t, 1e-4), normal.z));
      vL = vec3(position.xz * box.zw, position.y * t);
      vAcross = 2. * (box.z < box.w ? position.x : position.z);
      vOwner = slab.z;
      gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
    }`;
  return unculled(
    new THREE.Mesh(
      geometry,
      new THREE.ShaderMaterial({
        uniforms: { ...uniforms, uRough: { value: 0.35 } },
        vertexShader: lineVertex,
        fragmentShader: copperFragment(common, finish, table),
      }),
    ),
  );
}
function copperFragment(common, finish, table) {
  return `
    ${common}
    varying vec3 vP, vN, vL, vAux;
    varying float vOwner, vAcross;
    uniform float uRough;
    void main() {
      if (realY(vP.y - vAux.y) > uStrip || vAux.x < 0.01) discard;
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
      vec3 e = heldColor(vAux.z) * g.a * (0.06 + 0.9 * filament) + g.rgb * (0.22 + 1.1 * filament);
      color = withMedium(color * vAux.x * uSurface, e, vP);
      ${finish}
    }`;
}

// ---- Vias ----------------------------------------------------------------------
function copperVias({ uniforms, common, finish, routeFilter }, geometry) {
  const vertexShader = `
    ${common}${routeFilter}
    attribute vec4 cut, span;
    varying vec3 vP, vN, vL, vAux;
    varying float vOwner, vAcross;
    void main() {${
      routeFilter
        ? `
      if (!visibleRoute()) { gl_Position = vec4(2., 2., 2., 1.); return; }`
        : ""
    }
      vAux = auxOf(cut.w, uNetAux);
      float bottom = liftY(span.x) + 0.5 * span.y * uGain - 0.02;
      float top = liftY(span.z) - 0.5 * span.w * uGain + 0.02;
      vP = vec3(cut.x + position.x * cut.z, mix(bottom, top, position.y + 0.5) + vAux.y, cut.y + position.z * cut.z);
      vN = normal;
      vL = vec3(position.xz * cut.z, 0.);
      vAcross = 0.8;
      vOwner = cut.w;
      gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
    }`;
  return unculled(
    new THREE.Mesh(
      geometry,
      new THREE.ShaderMaterial({
        uniforms: { ...uniforms, uRough: { value: 0.6 } },
        vertexShader,
        fragmentShader: copperFragment(common, finish, "uNetGlow"),
      }),
    ),
  );
}

// ---- Front end -------------------------------------------------------------------
function frontFragment(common, finish) {
  return `
    ${common}
    uniform vec3 uTopColor, uSideColor;
    uniform float uMetal, uGlowK, uGrain;
    varying vec3 vP, vN, vAux;
    varying float vOwner, vSide;
    void main() {
      if (vAux.x < 0.01) discard;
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
      color = withMedium(color * vAux.x * uSurface, g * uGlowK * (1. - 0.4 * side), vP);
      ${finish}
    }`;
}
const frontUniforms = (uniforms, look) => ({
  ...uniforms,
  uTopColor: { value: new THREE.Color(...look.top) },
  uSideColor: { value: new THREE.Color(...look.side) },
  uMetal: { value: look.metal },
  uGlowK: { value: look.glow },
  uGrain: { value: look.grain },
});

// Boxes with an optional flare at the base: diffusion and gates with spacers.
function frontBoxes({ uniforms, common, finish }, specs, look) {
  const frontVertex = `
    ${common}
    attribute vec4 box;   // world x, world z, size x, size z
    attribute vec4 slab;  // bottom, top, owner cell, spacer width
    varying vec3 vP, vN, vAux;
    varying float vOwner, vSide;
    void main() {
      vAux = auxOf(slab.z, uCellAux);
      vec2 half_ = 0.5 * box.zw;
      vec2 s = sign(position.xz);
      // Spacers flare across the gate's short axis.
      vec2 across = box.z < box.w ? vec2(1., 0.) : vec2(0., 1.);
      vec2 h = half_ + (position.y < 0. ? slab.w * across : vec2(0.));
      float t = slab.y - slab.x;
      vP = vec3(box.x + s.x * h.x, mix(slab.x, slab.y, position.y + 0.5) + vAux.y, box.y + s.y * h.y);
      vec2 tilt = across * slab.w / max(t, 1e-4);
      vN = abs(normal.y) > 0.5 ? normal : normalize(vec3(normal.x, dot(abs(normal.xz), tilt), normal.z));
      vSide = abs(normal.y) > 0.5 ? 0. : 1.;
      vOwner = slab.z;
      gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
    }`;
  const geometry = instancedGeometry(new THREE.BoxGeometry(1, 1, 1), specs, [
    ["box", 4],
    ["slab", 4],
  ]);
  return unculled(
    new THREE.Mesh(
      geometry,
      new THREE.ShaderMaterial({
        uniforms: frontUniforms(uniforms, look),
        vertexShader: frontVertex,
        fragmentShader: frontFragment(common, finish),
      }),
    ),
  );
}

// Tungsten plugs, slightly wider at the top where the contact etch opens.
function tungstenPlugs({ uniforms, common, finish }, specs) {
  const geometry = instancedGeometry(
    new THREE.CylinderGeometry(0.5, 0.38, 1, 10, 1, false),
    specs,
    [
      ["plug", 4],
      ["span", 2],
    ],
  );
  const vertexShader = `
    ${common}
    attribute vec4 plug;
    attribute vec2 span;
    varying vec3 vP, vN, vAux;
    varying float vOwner, vSide;
    void main() {
      vAux = auxOf(plug.w, uCellAux);
      vP = vec3(plug.x + position.x * plug.z, mix(span.x, span.y, position.y + 0.5) + vAux.y, plug.y + position.z * plug.z);
      vN = normal;
      vSide = abs(normal.y) > 0.5 ? 0. : 1.;
      vOwner = plug.w;
      gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
    }`;
  return unculled(
    new THREE.Mesh(
      geometry,
      new THREE.ShaderMaterial({
        uniforms: frontUniforms(uniforms, {
          top: [0.5, 0.51, 0.54],
          side: [0.44, 0.45, 0.48],
          metal: 0.9,
          glow: 0.25,
          grain: 140,
        }),
        vertexShader,
        fragmentShader: frontFragment(common, finish),
      }),
    ),
  );
}

// Trench oxide over the wells: glassy, dark, and faintly showing the N-well
// under the PMOS half of each row.
function trenchOxide({ uniforms, common, finish }, specs) {
  const STI = 0.012;
  const geometry = instancedGeometry(new THREE.BoxGeometry(1, 1, 1), specs, [
    ["cell", 4],
    ["meta", 4],
  ]);
  const vertexShader = `
    ${common}
    attribute vec4 cell, meta;
    varying vec3 vP, vN, vAux;
    varying vec2 vUV;
    varying vec4 vMeta;
    void main() {
      vAux = auxOf(meta.z, uCellAux);
      vP = vec3(cell.x + position.x * cell.z, (position.y + 0.5) * ${STI.toFixed(3)} + vAux.y, cell.y + position.z * cell.w);
      vN = normal;
      // Macro coordinates: u along the row, v from the ground rail.
      vUV = vec2((position.x + 0.5) * cell.z, (0.5 - position.z) * cell.w);
      if (meta.x > 0.5) vUV.y = cell.w - vUV.y;
      vMeta = meta;
      gl_Position = projectionMatrix * viewMatrix * vec4(vP, 1.);
    }`;
  const fragmentShader = `
    ${common}
    varying vec3 vP, vN, vAux;
    varying vec2 vUV;
    varying vec4 vMeta;
    void main() {
      if (vAux.x < 0.01) discard;
      float nwell = smoothstep(0.69, 0.71, vUV.y);
      vec3 color = mix(vec3(0.018, 0.022, 0.028), vec3(0.026, 0.021, 0.030), nwell);
      color *= 0.85 + 0.3 * noise(vP.xz * 25.);
      vec3 n = normalize(vN), V = normalize(cameraPosition - vP);
      float lit = daylight(vP.y);
      color *= (0.6 + 0.5 * lit) * (0.35 + 0.65 * max(n.y, 0.));
      float c = 1. - max(dot(n, V), 0.);
      color += (0.02 + 0.4 * pow(c, 5.)) * environment(reflect(-V, n), vP.y) * 0.5;
      color = withMedium(color * vAux.x, vec3(0.), vP);
      ${finish}
    }`;
  return unculled(
    new THREE.Mesh(geometry, new THREE.ShaderMaterial({ uniforms, vertexShader, fragmentShader })),
  );
}

// ---- Bulk: substrate, dielectric films, the medium beyond ------------------------
function plainMaterial({ uniforms, common }, fragment, extra = {}) {
  return new THREE.ShaderMaterial({
    uniforms,
    ...extra,
    vertexShader: `${common}
      varying vec3 vP, vN;
      void main() {
        vec4 p = modelMatrix * vec4(position, 1.);
        vP = p.xyz; vN = normalize(mat3(modelMatrix) * normal);
        gl_Position = projectionMatrix * viewMatrix * p;
      }`,
    fragmentShader: `${common}
      varying vec3 vP, vN;
      ${fragment}`,
  });
}

function substrate(shading, W, D) {
  const mesh = new THREE.Mesh(
    new THREE.BoxGeometry(W + 0.2, 6, D + 0.2),
    plainMaterial(
      shading,
      `
    void main() {
      vec3 n = normalize(vN), V = normalize(cameraPosition - vP);
      float m = noise(vP.xz * 0.8) * 0.5 + noise(vP.xz * 9.) * 0.5;
      vec3 color = vec3(0.028, 0.031, 0.037) * (0.8 + 0.4 * m);
      color += 0.25 * uLamp * daylight(vP.y) * pow(max(dot(reflect(-V, n), uLampDir), 0.), 40.);
      color = withMedium(color, vec3(0.), vP);
      ${shading.finish}
    }`,
    ),
  );
  mesh.position.y = -3.001;
  return mesh;
}

// Etch-stop interfaces over each routing layer and the outer surface. Thin
// nitride and carbide films reflect with interference colour.
function dielectricFilm(shading) {
  return plainMaterial(
    shading,
    `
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
    }`,
    { transparent: true, depthWrite: false, side: THREE.DoubleSide },
  );
}

// The far field: the medium itself, then darkness.
function mediumSky(shading) {
  const sky = new THREE.Mesh(
    new THREE.SphereGeometry(1, 32, 16),
    plainMaterial(
      shading,
      `
    void main() {
      vec3 dir = normalize(vP - cameraPosition);
      vec3 far = cameraPosition + dir * 4000.;
      vec3 color = withMedium(vec3(0.004, 0.006, 0.009) + 0.012 * max(dir.y, 0.), vec3(0.), far);
      ${shading.finish}
    }`,
      { side: THREE.BackSide, depthWrite: false },
    ),
  );
  sky.renderOrder = -1;
  return unculled(sky);
}
