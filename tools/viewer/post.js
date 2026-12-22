"use strict";

// HDR post-processing for the stack look: the scene renders into a
// multisampled half-float plate, a five-level separable blur pyramid spreads
// light above `threshold`, and the composite adds the near and wide halos,
// rolls off highlights, vignettes, fades and adds fine grain.
function bloomPost(renderer, width, height, { threshold = 0.95 } = {}) {
  const hdr = { type: THREE.HalfFloatType };
  const plate = new THREE.WebGLRenderTarget(width, height, { ...hdr, samples: 4 });
  const divisors = [2, 4, 8, 16, 32];
  const levels = divisors.map((d) =>
    [0, 1].map(
      () =>
        new THREE.WebGLRenderTarget(Math.ceil(width / d), Math.ceil(height / d), {
          ...hdr,
          depthBuffer: false,
        }),
    ),
  );
  const quadScene = new THREE.Scene(),
    quadCamera = new THREE.Camera();
  const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), []);
  quad.frustumCulled = false;
  quadScene.add(quad);
  const vertexShader =
    "varying vec2 uv0; void main() { uv0 = uv; gl_Position = vec4(position.xy, 0., 1.); }";
  const blur = new THREE.ShaderMaterial({
    vertexShader,
    depthTest: false,
    depthWrite: false,
    uniforms: {
      source: { value: null },
      stride: { value: new THREE.Vector2() },
      threshold: { value: -1 },
    },
    fragmentShader: `
      varying vec2 uv0;
      uniform sampler2D source;
      uniform vec2 stride;
      uniform float threshold;
      vec3 tap(float o) {
        vec3 c = texture2D(source, uv0 + o * stride).rgb;
        if (threshold < 0.) return c;
        float peak = max(max(c.r, c.g), c.b);
        return c * smoothstep(threshold, threshold + 0.6, peak);
      }
      void main() {
        vec3 c = 0.2270 * tap(0.) + 0.3162 * (tap(1.385) + tap(-1.385)) + 0.0703 * (tap(3.231) + tap(-3.231));
        gl_FragColor = vec4(c, 1.);
      }`,
  });
  const composite = new THREE.ShaderMaterial({
    vertexShader,
    depthTest: false,
    depthWrite: false,
    uniforms: {
      plate: { value: plate.texture },
      strength: { value: 1 },
      fade: { value: 1 },
      haze: { value: 1 },
      grainSeed: { value: 0 },
      ...Object.fromEntries(levels.map(([, b], i) => ["g" + i, { value: b.texture }])),
    },
    fragmentShader: `
      varying vec2 uv0;
      uniform sampler2D plate, g0, g1, g2, g3, g4;
      uniform float strength, fade, haze, grainSeed;
      void main() {
        vec3 base = texture2D(plate, uv0).rgb;
        vec3 near = 0.5 * texture2D(g0, uv0).rgb + 0.5 * texture2D(g1, uv0).rgb;
        // The widest levels read as light scattered by the dielectric.
        vec3 wide = 0.45 * texture2D(g2, uv0).rgb + 0.4 * texture2D(g3, uv0).rgb + 0.35 * texture2D(g4, uv0).rgb;
        vec3 c = base + strength * (near + haze * wide);
        float peak = max(max(c.r, c.g), c.b);
        if (peak > 0.75) { float x = peak - 0.75; c *= (0.75 + x / (1. + 1.6 * x)) / peak; }
        vec2 v = uv0 - 0.5;
        c *= fade * (1. - 0.6 * dot(v, v));
        // Fine grain hides banding in the dark medium.
        float n = fract(sin(dot(uv0 * 1000. + grainSeed, vec2(12.9898, 78.233))) * 43758.5453);
        c += (n - 0.5) * 0.012;
        gl_FragColor = vec4(max(c, 0.), 1.);
        #include <colorspace_fragment>
      }`,
  });
  function pass(material, target) {
    quad.material = material;
    renderer.setRenderTarget(target);
    renderer.render(quadScene, quadCamera);
  }
  return {
    dispose() {
      plate.dispose();
      for (const pair of levels) for (const target of pair) target.dispose();
      quad.geometry.dispose();
      blur.dispose();
      composite.dispose();
    },
    setSize(w, h) {
      if (w === plate.width && h === plate.height) return;
      plate.setSize(w, h);
      levels.forEach((pair, i) =>
        pair.forEach((t) => t.setSize(Math.ceil(w / divisors[i]), Math.ceil(h / divisors[i]))),
      );
    },
    render(scene, camera, { strength = 1, fade = 1, haze = 1, seed = 0 } = {}) {
      renderer.setRenderTarget(plate);
      renderer.render(scene, camera);
      let source = plate.texture;
      levels.forEach(([a, b], i) => {
        blur.uniforms.threshold.value = i === 0 ? threshold : -1;
        blur.uniforms.source.value = source;
        blur.uniforms.stride.value.set(1.6 / a.width, 0);
        pass(blur, a);
        blur.uniforms.threshold.value = -1;
        blur.uniforms.source.value = a.texture;
        blur.uniforms.stride.value.set(0, 1.6 / a.height);
        pass(blur, b);
        source = b.texture;
      });
      composite.uniforms.strength.value = strength;
      composite.uniforms.fade.value = fade;
      composite.uniforms.haze.value = haze;
      composite.uniforms.grainSeed.value = seed;
      pass(composite, null);
    },
  };
}
