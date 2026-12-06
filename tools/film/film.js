"use strict";

// A scripted die film. The physical viewer builds the routed scene; this
// script owns the camera path, the activity glow and the composited frame.
// Every frame is a pure function of its index so playback and export agree.
(async () => {
  const unpack = async id => {
    const text = document.getElementById(id).textContent.trim();
    const bytes = Uint8Array.from(atob(text), c => c.charCodeAt(0));
    return new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).json();
  };
  const [def, ...lefs] = await unpack("film-geometry");
  const activity = await unpack("film-activity");
  const edit = JSON.parse(document.getElementById("film-edit").textContent);
  const layout = parseLayout(def, lefs);
  if (layout.name !== activity.design) throw Error("Activity belongs to " + activity.design);
  document.querySelector("main").hidden = false;
  document.getElementById("loader").hidden = true;
  openLayout(layout, await loadWaferSurface(def, layout.name), []);
  const stage = globalThis.dieStage;
  const { scene, camera, renderer, stack, instances, wafer, surface, centerX, centerY } = stage;
  const W = edit.width, H = edit.height, fps = edit.fps;
  const count = Math.round(edit.duration * fps);

  // ---- Activity glow -------------------------------------------------------
  // Additive copies of every animated wire, via and driving cell. Black
  // instances contribute nothing, so idle geometry keeps its normal finish.
  const glow = () => new THREE.MeshBasicMaterial({
    color: 0xffffff, blending: THREE.AdditiveBlending, transparent: true, depthWrite: false, toneMapped: false
  });
  const clock = new Set(activity.clock);
  const nets = activity.nets.map(([index, initial, toggles, driver]) =>
    ({ index, initial, toggles, driver, clock: clock.has(index), spans: [] }));
  const perLayer = new Map();
  const viaLayer = new Map();
  const add = (map, layer, net, spec) => {
    if (!map.has(layer)) map.set(layer, { specs: [], owners: [] });
    const group = map.get(layer);
    group.specs.push(spec);
    group.owners.push(net);
  };
  for (const net of nets) {
    const [, , segments, vias] = layout.nets[net.index];
    for (const [layer, ax, ay, bx, by, w] of segments) {
      const t = layout.layers[layer].thickness;
      add(perLayer, layer, net, [(ax + bx) / 2, (ay + by) / 2, 0,
        Math.abs(ax - bx) + w + 0.05, t * 1.35 + 0.02, Math.abs(ay - by) + w + 0.05]);
    }
    for (const [layer, x, y] of vias) add(viaLayer, layer, net, [x, y, 0.5, 0.17, 1, 0.17]);
  }
  const overlays = [];
  function attach(map, parentOf, follow) {
    for (const [layer, { specs, owners }] of map) {
      const parent = parentOf(layer);
      if (!parent) continue;
      const mesh = instances(specs, glow());
      mesh.instanceColor = new THREE.InstancedBufferAttribute(new Float32Array(specs.length * 3), 3);
      mesh.frustumCulled = false;
      parent.add(mesh);
      owners.forEach((net, i) => net.spans.push([mesh.instanceColor.array, i * 3]));
      overlays.push({ mesh, follow: follow?.(layer) });
    }
  }
  attach(perLayer, layer => stack.get(layer));
  // Vias stretch between levels; mirror the viewer's signal-via transform.
  attach(viaLayer, layer => stack.get(layer),
    layer => stage.viaMeshes.find(v => v.metal === layer && !v.powerOnly)?.via);
  const cellSpecs = [], cellOwners = [];
  for (const net of nets) {
    if (net.driver < 0) continue;
    const [, , x, y, w, h] = layout.cells[net.driver];
    cellSpecs.push([x + w / 2, y + h / 2, 0, w * 0.94, 0.52, h * 0.9]);
    cellOwners.push(net);
  }
  const cellGlow = instances(cellSpecs, glow());
  cellGlow.instanceColor = new THREE.InstancedBufferAttribute(new Float32Array(cellSpecs.length * 3), 3);
  cellGlow.frustumCulled = false;
  scene.add(cellGlow);
  cellOwners.forEach((net, i) => net.spans.push([cellGlow.instanceColor.array, i * 3, true]));

  const palette = edit.palette;
  function paint(tick, tau, power) {
    for (const net of nets) {
      const list = net.toggles;
      let lo = 0, hi = list.length;
      while (lo < hi) { const mid = (lo + hi) >> 1; if (list[mid] <= tick) lo = mid + 1; else hi = mid; }
      const value = net.initial ^ (lo & 1);
      const flash = lo ? Math.exp(-(tick - list[lo - 1]) / tau) : 0;
      const tone = net.clock ? palette.clock : palette.signal;
      for (const [array, offset, isCell] of net.spans) {
        const level = isCell ? 0 : value * tone.level;
        const burst = flash * (isCell ? palette.cell.flash : tone.flash);
        const hot = isCell ? palette.cell.hot : tone.hot;
        array[offset] = power * (tone.on[0] * level + hot[0] * burst);
        array[offset + 1] = power * (tone.on[1] * level + hot[1] * burst);
        array[offset + 2] = power * (tone.on[2] * level + hot[2] * burst);
      }
    }
    for (const { mesh, follow } of overlays) {
      mesh.instanceColor.needsUpdate = true;
      if (follow) {
        mesh.position.copy(follow.position);
        mesh.scale.copy(follow.scale);
        mesh.visible = follow.visible;
      }
    }
    cellGlow.instanceColor.needsUpdate = true;
  }

  // ---- Bloom ---------------------------------------------------------------
  const hdr = { type: THREE.HalfFloatType };
  const plate = new THREE.WebGLRenderTarget(W, H, { ...hdr, samples: 4 });
  const levels = [2, 4, 8, 16].map(d => [0, 1].map(() =>
    new THREE.WebGLRenderTarget(Math.ceil(W / d), Math.ceil(H / d), { ...hdr, depthBuffer: false })));
  const quadScene = new THREE.Scene();
  const quadCamera = new THREE.Camera();
  const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2));
  quad.frustumCulled = false;
  quadScene.add(quad);
  const vertexShader = "varying vec2 uv0; void main() { uv0 = uv; gl_Position = vec4(position.xy, 0., 1.); }";
  const blur = new THREE.ShaderMaterial({
    vertexShader, depthTest: false, depthWrite: false,
    uniforms: { source: { value: null }, stride: { value: new THREE.Vector2() }, threshold: { value: -1 } },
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
      }`
  });
  const composite = new THREE.ShaderMaterial({
    vertexShader, depthTest: false, depthWrite: false,
    uniforms: {
      plate: { value: plate.texture }, strength: { value: 1 }, fade: { value: 1 },
      g0: { value: levels[0][1].texture }, g1: { value: levels[1][1].texture },
      g2: { value: levels[2][1].texture }, g3: { value: levels[3][1].texture }
    },
    fragmentShader: `
      varying vec2 uv0;
      uniform sampler2D plate, g0, g1, g2, g3;
      uniform float strength, fade;
      void main() {
        vec3 base = texture2D(plate, uv0).rgb;
        vec3 bloom = 0.55 * texture2D(g0, uv0).rgb + 0.55 * texture2D(g1, uv0).rgb
                   + 0.45 * texture2D(g2, uv0).rgb + 0.35 * texture2D(g3, uv0).rgb;
        vec3 c = base + strength * bloom;
        // Roll off highlights instead of clipping hot wires to flat white.
        float peak = max(max(c.r, c.g), c.b);
        if (peak > 0.75) {
          float x = peak - 0.75;
          c *= (0.75 + x / (1. + 1.6 * x)) / peak;
        }
        vec2 v = uv0 - 0.5;
        c *= fade * (1. - 0.55 * dot(v, v));
        gl_FragColor = vec4(c, 1.);
        #include <colorspace_fragment>
      }`
  });
  function pass(material, target) {
    quad.material = material;
    renderer.setRenderTarget(target);
    renderer.render(quadScene, quadCamera);
  }
  function renderBloomed(strength, fade) {
    renderer.setRenderTarget(plate);
    renderer.render(scene, camera);
    let source = plate.texture;
    levels.forEach(([a, b], i) => {
      blur.uniforms.threshold.value = i === 0 ? edit.bloom.threshold : -1;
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
    pass(composite, null);
  }

  // ---- Timeline ------------------------------------------------------------
  const smooth = x => x * x * x * (x * (6 * x - 15) + 10);
  function segment(keys, t) {
    let i = keys.findLastIndex(k => k.t <= t);
    if (i < 0) i = 0;
    if (i >= keys.length - 1) return [keys.length - 1, keys.length - 1, 0];
    const a = keys[i], b = keys[i + 1];
    return [i, i + 1, (t - a.t) / (b.t - a.t)];
  }
  function scalar(keys, name, t) {
    const list = keys.filter(k => name in k);
    const [i, j, u] = segment(list, t);
    return THREE.MathUtils.lerp(list[i][name], list[j][name], smooth(Math.min(1, Math.max(0, u))));
  }
  // Centripetal-free Catmull-Rom through camera keys, eased per span so the
  // move settles into holds and accelerates out of them.
  function spline(all, name, t) {
    const keys = all.filter(k => name in k);
    const [i, j, u] = segment(keys, t);
    const p = k => new THREE.Vector3(...keys[Math.min(keys.length - 1, Math.max(0, k))][name]);
    const s = keys[i].ease === false ? u : smooth(Math.min(1, Math.max(0, u)));
    const [p0, p1, p2, p3] = [p(i - 1), p(i), p(j), p(j + 1)];
    const s2 = s * s, s3 = s2 * s;
    return p1.clone().multiplyScalar(2)
      .add(p2.clone().sub(p0).multiplyScalar(s))
      .add(p0.clone().multiplyScalar(2).sub(p1.clone().multiplyScalar(5)).add(p2.clone().multiplyScalar(4)).sub(p3).multiplyScalar(s2))
      .add(p1.clone().multiplyScalar(3).sub(p0).sub(p2.clone().multiplyScalar(3)).add(p3).multiplyScalar(s3))
      .multiplyScalar(0.5);
  }
  function tickAt(t) {
    const keys = edit.time;
    let i = keys.findLastIndex(k => k[0] <= t);
    if (i >= keys.length - 1) return keys.at(-1)[1];
    const [t0, k0] = keys[i], [t1, k1] = keys[i + 1];
    return k0 + (k1 - k0) * (t - t0) / (t1 - t0);
  }
  const world = ([x, y, z]) => new THREE.Vector3(x - centerX, z, centerY - y);

  // ---- Readouts ------------------------------------------------------------
  const readout = (name, tick) => {
    const r = activity.readouts[name];
    let value = r.initial;
    for (const [t, v] of r.events) { if (t > tick) break; value = v; }
    return value;
  };
  function lastRetire(tick) {
    const events = activity.readouts.retire_valid.events;
    let at = -1;
    for (const [t, v] of events) { if (t > tick) break; if (v === 1) at = t; }
    if (at < 0) return null;
    const write = readout("wb_write", at), rd = readout("wb_rd", at), data = readout("wb_data", at) >>> 0;
    return { at, pc: readout("retire_pc", at) >>> 0, write, rd, data };
  }
  const hex = n => "0x" + (n >>> 0).toString(16).padStart(8, "0");

  // ---- Frame ---------------------------------------------------------------
  const output = document.getElementById("film");
  output.width = W;
  output.height = H;
  const ctx = output.getContext("2d");
  renderer.setPixelRatio(1);
  function text(string, x, y, font, color, align = "left", alpha = 1) {
    if (alpha <= 0.001) return;
    ctx.globalAlpha = alpha;
    ctx.font = font;
    ctx.textAlign = align;
    ctx.fillStyle = color;
    ctx.fillText(string, x, y);
    ctx.globalAlpha = 1;
  }
  const fadeIn = (t, a, b) => Math.min(1, Math.max(0, (t - a) / (b - a)));
  function render(frame) {
    const t = frame / fps;
    const keys = edit.camera;
    const tick = Math.max(0, Math.min(activity.to - activity.from, tickAt(t)));
    const rate = Math.abs(tickAt(t + 1 / fps) - tickAt(t));
    const tau = Math.max(edit.glow.minTau, edit.glow.rateTau * rate);

    wafer.value = scalar(keys, "wafer", t);
    stage.setStack(scalar(keys, "spacing", t), null);
    if (surface) surface.surfaceWeight.value = 0;
    paint(tick, tau, scalar(keys, "power", t));

    const eye = world(spline(keys, "pos", t));
    const look = world(spline(keys, "look", t));
    const fov = scalar(keys, "fov", t);
    const distance = eye.distanceTo(look);
    const near = Math.max(0.02, distance * 0.004), far = 6000;
    camera.position.copy(eye);
    const pitch = Math.abs(look.clone().sub(eye).normalize().y);
    const north = pitch * pitch;
    camera.up.set(0, 1 - north, -north).normalize();
    camera.lookAt(look);
    camera.updateMatrixWorld();
    const top = near * Math.tan(THREE.MathUtils.degToRad(fov / 2)), right = top * W / H;
    camera.projectionMatrix.makePerspective(-right, right, top, -top, near, far);
    camera.projectionMatrixInverse.copy(camera.projectionMatrix).invert();
    renderer.setSize(W, H, false);
    renderBloomed(scalar(keys, "bloom", t), scalar(keys, "fade", t));
    ctx.drawImage(renderer.domElement, 0, 0, W, H);
    hud(t, tick);
  }

  const shade = (y0, y1, a0, a1) => {
    const g = ctx.createLinearGradient(0, y0, 0, y1);
    g.addColorStop(0, "rgba(0,0,0," + a0 + ")");
    g.addColorStop(1, "rgba(0,0,0," + a1 + ")");
    ctx.fillStyle = g;
    ctx.fillRect(0, y0, W, y1 - y0);
  };
  function hud(t, tick) {
    shade(0, 260, 0.55, 0);
    shade(H - 240, H, 0, 0.7);
    const ink = "#e9e2d3", dim = "rgba(233,226,211,0.62)", accent = "#f3c47a";
    const titleAlpha = Math.min(fadeIn(t, 0.6, 1.8), 1 - fadeIn(t, 6.5, 7.5)) +
      Math.min(fadeIn(t, edit.duration - 4.5, edit.duration - 3.5), 1);
    const [title, subtitle] = t < edit.duration / 2 ? edit.titles.open : edit.titles.close;
    text(title, 96, 140, "600 58px 'Helvetica Neue', Helvetica, Arial, sans-serif", ink, "left", titleAlpha);
    text(subtitle, 98, 192, "400 26px 'Helvetica Neue', Helvetica, Arial, sans-serif", dim, "left", titleAlpha);

    const liveAlpha = scalar(edit.camera, "power", t) * (1 - fadeIn(t, edit.duration - 4.5, edit.duration - 3.5));
    if (liveAlpha > 0.01) {
      const mono = "500 26px Menlo, 'SF Mono', Consolas, monospace";
      const reset = readout("reset", tick);
      const cycle = Math.floor(tick / 2);
      text("CYCLE " + String(cycle).padStart(4, "0") + (reset ? "   RESET" : ""), 96, H - 150, mono, reset ? accent : ink, "left", liveAlpha);
      text("FETCH " + hex(readout("imem_req_addr", tick)), 96, H - 112, mono, dim, "left", liveAlpha);
      const r = lastRetire(tick);
      if (r) {
        const program = edit.programs.find(p => r.at + activity.from >= p.from && r.at + activity.from < p.to);
        const asm = program?.asm[String(r.pc)] ?? "";
        const age = (tick - r.at) / Math.max(1, edit.glow.captionTicks);
        const pop = Math.exp(-age * 2);
        const effect = r.write && r.rd ? "r" + r.rd + " ← " + (r.data | 0) : "";
        text("RETIRE " + hex(r.pc) + "  " + asm, 96, H - 74, mono, ink, "left", liveAlpha);
        if (effect) text(effect, W - 96, H - 74, "600 44px Menlo, 'SF Mono', Consolas, monospace",
          pop > 0.2 ? accent : ink, "right", liveAlpha);
      }
      text(edit.credit, W - 96, H - 150, "400 22px 'Helvetica Neue', Helvetica, Arial, sans-serif", dim, "right", liveAlpha);
      text(edit.credit2, W - 96, H - 120, "400 22px 'Helvetica Neue', Helvetica, Arial, sans-serif", dim, "right", liveAlpha);
    }
    for (const caption of edit.captions) {
      const alpha = Math.min(fadeIn(t, caption.from, caption.from + 0.5), 1 - fadeIn(t, caption.to - 0.5, caption.to));
      text(caption.text, W / 2, 150, "500 34px 'Helvetica Neue', Helvetica, Arial, sans-serif", ink, "center", alpha);
    }
  }

  window.circuitClip = { count, fps, canvas: output, render };
  // Interactive preview: play in real time unless the exporter is driving.
  if (location.hash !== "#export") {
    let start = performance.now(), paused = false, frame = 0;
    const params = new URLSearchParams(location.hash.slice(1));
    if (params.has("t")) frame = Math.round(Number(params.get("t")) * fps);
    if (params.has("pause")) paused = true;
    start -= frame * 1000 / fps;
    addEventListener("keydown", e => {
      if (e.key === " ") { paused = !paused; start = performance.now() - frame * 1000 / fps; }
      if (e.key === "ArrowRight") frame = Math.min(count - 1, frame + (e.shiftKey ? fps : 1));
      if (e.key === "ArrowLeft") frame = Math.max(0, frame - (e.shiftKey ? fps : 1));
      if (paused) render(frame);
    });
    const loop = now => {
      if (!paused) {
        frame = Math.floor((now - start) * fps / 1000) % count;
        render(frame);
      }
      requestAnimationFrame(loop);
    };
    render(frame);
    requestAnimationFrame(loop);
  }
})().catch(error => {
  document.body.dataset.filmError = error.stack || error.message;
  console.error(error);
});
