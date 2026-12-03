"use strict";

// Keep the sharp layout at display resolution. Only the light halo is softened.
function makeBloom(renderer) {
  const plate = new THREE.WebGLRenderTarget(1, 1);
  plate.samples = renderer.capabilities.isWebGL2 ? Math.min(4, renderer.capabilities.maxSamples) : 0;
  const blurX = new THREE.WebGLRenderTarget(1, 1, { depthBuffer: false });
  const blurY = blurX.clone();
  const quadScene = new THREE.Scene();
  const quadCamera = new THREE.Camera();
  const vertexShader = `
    varying vec2 coord;
    void main() {
      coord = uv;
      gl_Position = vec4(position.xy, 0.0, 1.0);
    }`;
  const blur = new THREE.ShaderMaterial({
    vertexShader, depthTest: false, depthWrite: false,
    uniforms: { source: { value: null }, stride: { value: new THREE.Vector2() }, extract: { value: false } },
    fragmentShader: `
      varying vec2 coord;
      uniform sampler2D source;
      uniform vec2 stride;
      uniform bool extract;
      vec3 sampleLight(float offset) {
        vec3 c = texture2D(source, coord + offset * stride).rgb;
        float peak = max(max(c.r, c.g), c.b);
        return extract ? c * smoothstep(0.14, 0.55, peak) : c;
      }
      void main() {
        vec3 glow = 0.227027 * sampleLight(0.0);
        glow += 0.316216 * (sampleLight(1.385) + sampleLight(-1.385));
        glow += 0.070270 * (sampleLight(3.231) + sampleLight(-3.231));
        gl_FragColor = vec4(glow, 1.0);
      }`
  });
  const composite = new THREE.ShaderMaterial({
    vertexShader, depthTest: false, depthWrite: false,
    uniforms: { plate: { value: plate.texture }, glow: { value: blurY.texture } },
    fragmentShader: `
      varying vec2 coord;
      uniform sampler2D plate;
      uniform sampler2D glow;
      void main() {
        vec3 color = texture2D(plate, coord).rgb + 1.1 * texture2D(glow, coord).rgb;
        gl_FragColor = vec4(color, 1.0);
        #include <colorspace_fragment>
      }`
  });
  const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), blur);
  quad.frustumCulled = false;
  quadScene.add(quad);
  const size = new THREE.Vector2();
  return function render(scene, camera) {
    renderer.getDrawingBufferSize(size);
    plate.setSize(size.x, size.y);
    const w = Math.max(1, Math.ceil(size.x / 2));
    const h = Math.max(1, Math.ceil(size.y / 2));
    blurX.setSize(w, h);
    blurY.setSize(w, h);
    renderer.setRenderTarget(plate);
    renderer.render(scene, camera);
    quad.material = blur;
    const radius = 2 * renderer.getPixelRatio();
    blur.uniforms.stride.value.set(radius / size.x, 0);
    blur.uniforms.source.value = plate.texture;
    blur.uniforms.extract.value = true;
    renderer.setRenderTarget(blurX);
    renderer.render(quadScene, quadCamera);
    blur.uniforms.stride.value.set(0, radius / size.y);
    blur.uniforms.source.value = blurX.texture;
    blur.uniforms.extract.value = false;
    renderer.setRenderTarget(blurY);
    renderer.render(quadScene, quadCamera);
    quad.material = composite;
    renderer.setRenderTarget(null);
    renderer.render(quadScene, quadCamera);
  };
}

function siliconFinish(material, wafer) {
  material.onBeforeCompile = (shader) => {
    shader.uniforms.wafer = wafer;
    shader.vertexShader = 'varying vec3 surface;\nvarying vec3 face;\n' + shader.vertexShader
      .replace('#include <begin_vertex>', '#include <begin_vertex>\n surface = position; face = normal;');
    shader.fragmentShader = 'uniform float wafer;\nvarying vec3 surface;\nvarying vec3 face;\n' + shader.fragmentShader
      .replace('#include <color_fragment>', `
        #include <color_fragment>
        float sheen = smoothstep(-0.7, 0.6, dot(surface.xz, vec2(0.85, 0.52)));
        vec3 film = mix(vec3(0.011, 0.032, 0.046), vec3(0.070, 0.048, 0.095), sheen);
        float band = dot(surface.xz, vec2(0.64, 0.90));
        vec3 oxide = 0.046 + 0.027 * cos(6.0 * band + vec3(1.1, 3.3, 4.7));
        film = mix(film, oxide, wafer);
        float rim = smoothstep(0.489, 0.499, max(abs(surface.x), abs(surface.z)));
        diffuseColor.rgb = mix(film * 0.44, film + rim * vec3(0.09, 0.13, 0.16), max(face.y, 0.0));
      `);
  };
}
