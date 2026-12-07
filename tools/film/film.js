"use strict";

// A scripted die film. scene.js builds the routed die; this script owns the
// timeline, activity glow, camera, bloom, on-screen readouts and the director
// tools. Every frame is a pure function of its index, so preview and export
// agree exactly.
(async () => {
  const unpack = async id => {
    const text = document.getElementById(id).textContent.trim();
    const bytes = Uint8Array.from(atob(text), c => c.charCodeAt(0));
    return new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).json();
  };
  const params = new URLSearchParams(location.hash.slice(1));
  const [def, ...lefs] = await unpack("film-geometry");
  const activity = await unpack("film-activity");
  // `#edit=/tools/film/shots/x.json` reloads the shot from a dev server, so
  // camera and timing changes need only a page refresh.
  const embedded = id => JSON.parse(document.getElementById(id).textContent);
  const shot = params.get("edit") ? await (await fetch(params.get("edit"), { cache: "no-store" })).json()
    : embedded("film-edit");
  const edit = resolveFilmShot(embedded("film-defaults"), shot, activity);
  const layout = parseLayout(def, lefs);
  if (layout.name !== activity.design) throw Error("Activity belongs to " + activity.design);
  const W = edit.width, H = edit.height, fps = edit.fps;
  const count = Math.round(edit.duration * fps);

  const renderer = new THREE.WebGLRenderer({ antialias: false });
  renderer.setPixelRatio(1);
  renderer.setSize(W, H, false);
  const silicon = buildSilicon(layout, edit.look);
  const { scene, centerX, centerY } = silicon;
  const camera = new THREE.PerspectiveCamera(40, W / H, 0.05, 8000);

  // ---- Activity ------------------------------------------------------------
  const clock = new Set(activity.clock);
  // Pipeline stages: 0-4 IF..WB, 5 register file, 6 everything else.
  const OTHER = 6;
  const stageOfNet = index => clock.has(index) ? OTHER : activity.stages.nets[index];
  const stageOfCell = cell => activity.stages.cells[cell];
  const nets = activity.nets.map(([index, initial, toggles, driver]) =>
    ({ owner: silicon.netOwner.get(index), initial, toggles, driver, clock: clock.has(index),
      stage: stageOfNet(index), driverStage: driver >= 0 ? stageOfCell(driver) : OTHER }));
  const netTexels = silicon.netGlow.image.data, cellTexels = silicon.cellGlow.image.data;
  const palette = edit.palette;
  const stageColor = edit.stages.colors;
  const stageHot = stageColor.map(c => c.map(v => v * edit.stages.hot));
  const mixed = (a, b, u) => u <= 0 ? a : [0, 1, 2].map(i => a[i] + (b[i] - a[i]) * u);
  const ownerStages = silicon.ownedNets.map(stageOfNet);
  let auxKey = "";
  // Visibility, lift and stage index per owner, for the shaders.
  function arrange({ focus, lift, tint, surface, grid }) {
    silicon.uniforms.uTint.value = tint;
    silicon.uniforms.uSurface.value = surface;
    stageColor.forEach((c, i) => silicon.uniforms.uStageColor.value[i].setRGB(...c));
    silicon.uniforms.uNeutral.value.set(grid, lift[OTHER], OTHER);
    const key = focus.join() + "|" + lift.join();
    if (key === auxKey) return;
    auxKey = key;
    const fill = (texels, stageOf, count) => {
      for (let i = 0; i < count; ++i) {
        const s = stageOf(i);
        texels[i * 4] = focus[s];
        texels[i * 4 + 1] = lift[s];
        texels[i * 4 + 2] = s;
      }
    };
    fill(silicon.netAux.image.data, i => ownerStages[i], ownerStages.length);
    fill(silicon.cellAux.image.data, stageOfCell, layout.cells.length);
    silicon.netAux.needsUpdate = silicon.cellAux.needsUpdate = true;
  }
  function paint(tick, tau, power, { focus, tint, wash }) {
    if (wash > 0) {
      for (let cell = 0; cell < layout.cells.length; ++cell) {
        const s = stageOfCell(cell), k = wash * focus[s] * edit.stages.wash;
        for (let c = 0; c < 3; ++c) cellTexels[cell * 4 + c] = k * stageColor[s][c];
      }
    } else cellTexels.fill(0);
    for (const net of nets) {
      const list = net.toggles;
      let lo = 0, hi = list.length;
      while (lo < hi) { const mid = (lo + hi) >> 1; if (list[mid] <= tick) lo = mid + 1; else hi = mid; }
      const value = net.initial ^ (lo & 1);
      const flash = lo ? Math.exp(-(tick - list[lo - 1]) / tau) : 0;
      const tone = net.clock ? palette.clock : palette.signal;
      const f = focus[net.stage];
      if (net.owner !== undefined) {
        const o = net.owner * 4;
        const hot = net.clock ? tone.hot : mixed(tone.hot, stageHot[net.stage], tint);
        const k = wash * f * edit.stages.wash;
        for (let c = 0; c < 3; ++c)
          netTexels[o + c] = f * power * hot[c] * tone.flash * flash + k * stageColor[net.stage][c];
        netTexels[o + 3] = net.clock ? 0 : f * power * tone.level * value;
      }
      if (net.driver >= 0 && !net.clock) {
        const o = net.driver * 4, s = net.driverStage;
        const hot = mixed(palette.cell.hot, stageHot[s], tint);
        for (let c = 0; c < 3; ++c)
          cellTexels[o + c] = Math.max(cellTexels[o + c], focus[s] * power * hot[c] * palette.cell.flash * flash);
      }
    }
    silicon.netGlow.needsUpdate = true;
    silicon.cellGlow.needsUpdate = true;
  }

  // ---- Bloom ---------------------------------------------------------------
  const hdr = { type: THREE.HalfFloatType };
  const plate = new THREE.WebGLRenderTarget(W, H, { ...hdr, samples: 4 });
  const levels = [2, 4, 8, 16, 32].map(d => [0, 1].map(() =>
    new THREE.WebGLRenderTarget(Math.ceil(W / d), Math.ceil(H / d), { ...hdr, depthBuffer: false })));
  const quadScene = new THREE.Scene(), quadCamera = new THREE.Camera();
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
      plate: { value: plate.texture }, strength: { value: 1 }, fade: { value: 1 }, haze: { value: 1 },
      grainSeed: { value: 0 },
      ...Object.fromEntries(levels.map(([, b], i) => ["g" + i, { value: b.texture }]))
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
      }`
  });
  function pass(material, target) {
    quad.material = material;
    renderer.setRenderTarget(target);
    renderer.render(quadScene, quadCamera);
  }
  function renderBloomed(strength, fade, haze, seed) {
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
    composite.uniforms.haze.value = haze;
    composite.uniforms.grainSeed.value = seed;
    pass(composite, null);
  }

  // ---- Timeline ------------------------------------------------------------
  const smooth = x => x * x * x * (x * (6 * x - 15) + 10);
  const clamp01 = x => Math.min(1, Math.max(0, x));
  function segment(keys, t) {
    let i = keys.findLastIndex(k => k.t <= t);
    if (i < 0) i = 0;
    if (i >= keys.length - 1) return [keys.length - 1, keys.length - 1, 0];
    return [i, i + 1, (t - keys[i].t) / (keys[i + 1].t - keys[i].t)];
  }
  function scalar(name, t, fallback) {
    const list = edit.camera.filter(k => name in k);
    if (!list.length) return fallback;
    const [i, j, u] = segment(list, t);
    return THREE.MathUtils.lerp(list[i][name], list[j][name], list[i].ease === false ? clamp01(u) : smooth(clamp01(u)));
  }
  // Per-stage arrays interpolate element by element.
  function vector(name, t, fallback) {
    const list = edit.camera.filter(k => name in k);
    if (!list.length) return fallback;
    const [i, j, u] = segment(list, t), e = list[i].ease === false ? clamp01(u) : smooth(clamp01(u));
    return list[i][name].map((v, k) => THREE.MathUtils.lerp(v, list[j][name][k], e));
  }
  // Catmull-Rom through the keys that set this property, eased per span so
  // moves settle into holds and accelerate out of them.
  function spline(name, t) {
    const keys = edit.camera.filter(k => name in k);
    const [i, j, u] = segment(keys, t);
    const p = k => new THREE.Vector3(...keys[Math.min(keys.length - 1, Math.max(0, k))][name]);
    const s = keys[i].ease === false ? clamp01(u) : smooth(clamp01(u));
    const [p0, p1, p2, p3] = [p(i - 1), p(i), p(j), p(j + 1)];
    const s2 = s * s, s3 = s2 * s;
    return p1.clone().multiplyScalar(2)
      .add(p2.clone().sub(p0).multiplyScalar(s))
      .add(p0.clone().multiplyScalar(2).sub(p1.clone().multiplyScalar(5)).add(p2.clone().multiplyScalar(4)).sub(p3).multiplyScalar(s2))
      .add(p1.clone().multiplyScalar(3).sub(p0).sub(p2.clone().multiplyScalar(3)).add(p3).multiplyScalar(s3))
      .multiplyScalar(0.5);
  }
  // Camera keys are DEF microns with a third coordinate in scene height.
  const world = ([x, y, z]) => new THREE.Vector3(x - centerX, z, centerY - y);
  const layout3 = v => [+(v.x + centerX).toFixed(2), +(centerY - v.z).toFixed(2), +v.y.toFixed(2)];

  // ---- Readouts ------------------------------------------------------------
  const readout = (name, tick) => {
    const r = activity.readouts[name];
    let value = r.initial;
    for (const [t, v] of r.events) { if (t > tick) break; value = v; }
    return value;
  };
  function lastRetire(tick) {
    return activity.retirements.findLast(event => event.at <= tick);
  }
  const hex = n => "0x" + (n >>> 0).toString(16).padStart(8, "0");
  const asmAt = (pc, absolute) =>
    (edit.programs ?? []).find(p => absolute >= p.from && absolute < p.to)?.asm[String(pc)];

  // Each stage's label sits over its densest patch of cells.
  const anchors = (() => {
    const bin = 10, grid = new Map();
    layout.cells.forEach(([, master, x, y, w, h], cell) => {
      if (/^(FILLCELL|TAPCELL)/.test(master)) return;
      const key = stageOfCell(cell) + "," + Math.floor((x + w / 2) / bin) + "," + Math.floor((y + h / 2) / bin);
      grid.set(key, (grid.get(key) ?? 0) + 1);
    });
    return Array.from({ length: 7 }, (_, s) => {
      let best = [0, centerX, centerY];
      for (const [key] of grid) {
        const [k, i, j] = key.split(",").map(Number);
        if (k !== s) continue;
        let n = 0;
        for (let di = -1; di <= 1; ++di) for (let dj = -1; dj <= 1; ++dj) n += grid.get(s + "," + (i + di) + "," + (j + dj)) ?? 0;
        if (n > best[0]) best = [n, (i + 0.5) * bin, (j + 0.5) * bin];
      }
      return best.slice(1);
    });
  })();
  const css = (c, a = 1) => "rgba(" + c.map(v => Math.round(255 * Math.min(1, Math.pow(v, 0.8)))).join(",") + "," + a + ")";

  // ---- Frame ---------------------------------------------------------------
  const output = document.getElementById("film");
  output.width = W;
  output.height = H;
  const ctx = output.getContext("2d");
  const free = { on: false, pos: new THREE.Vector3(), yaw: 0, pitch: 0, fov: 45 };
  let last = { t: 0, tick: 0, spacing: 1 };
  function render(frame) {
    const t = frame / fps;
    const tick = Math.max(0, Math.min(activity.to - activity.from, filmTickAt(edit.time, t)));
    const rate = Math.abs(filmTickAt(edit.time, t + 1 / fps) - tick);
    const tau = Math.max(edit.glow.minTau, edit.glow.rateTau * rate);
    const spacing = scalar("spacing", t, 1);
    if (free.on) {
      camera.position.copy(free.pos);
      camera.rotation.set(free.pitch, free.yaw, 0, "YXZ");
      camera.fov = free.fov;
    } else {
      const eye = world(spline("pos", t)), look = world(spline("look", t));
      camera.position.copy(eye);
      // Near-vertical views keep die north up instead of rolling with the path.
      const pitch = Math.abs(look.clone().sub(eye).normalize().y);
      camera.up.set(0, 1 - pitch * pitch, -pitch * pitch).normalize();
      camera.lookAt(look);
      camera.fov = scalar("fov", t, 40);
    }
    camera.near = Math.max(0.01, Math.min(1, Math.abs(camera.position.y) * 0.004));
    camera.updateProjectionMatrix();
    camera.updateMatrixWorld();
    silicon.update(camera, spacing, scalar("gain", t, undefined), scalar("fog", t, undefined), scalar("strip", t, 1e3));
    const stage = { focus: vector("focus", t, [1, 1, 1, 1, 1, 1, 1]), lift: vector("lift", t, [0, 0, 0, 0, 0, 0, 0]),
      tint: scalar("tint", t, 0), wash: scalar("wash", t, 0), surface: scalar("surface", t, 1) };
    stage.grid = scalar("grid", t, stage.focus[OTHER]);
    arrange(stage);
    paint(tick, tau, scalar("power", t, 1), stage);
    renderBloomed(scalar("bloom", t, 1), scalar("fade", t, 1), scalar("haze", t, 1), frame % 97);
    ctx.drawImage(renderer.domElement, 0, 0, W, H);
    hud(t, tick, stage);
    last = { t, tick, spacing };
  }

  function text(string, x, y, font, color, align = "left", alpha = 1) {
    if (alpha <= 0.001 || !string) return;
    ctx.globalAlpha = alpha;
    ctx.font = font;
    ctx.textAlign = align;
    ctx.fillStyle = color;
    ctx.fillText(string, x, y);
    ctx.globalAlpha = 1;
  }
  const fadeIn = (t, a, b) => clamp01((t - a) / (b - a));
  const shade = (y0, y1, a0, a1) => {
    const g = ctx.createLinearGradient(0, y0, 0, y1);
    g.addColorStop(0, "rgba(0,0,0," + a0 + ")");
    g.addColorStop(1, "rgba(0,0,0," + a1 + ")");
    ctx.fillStyle = g;
    ctx.fillRect(0, y0, W, y1 - y0);
  };
  const sans = (weight, size) => weight + " " + size + "px 'Helvetica Neue', Helvetica, Arial, sans-serif";
  const mono = (weight, size) => weight + " " + size + "px Menlo, 'SF Mono', Consolas, monospace";
  function rounded(x, y, w, h, r) {
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, r);
  }
  // Labels hang from a point on each stage's layer.
  function labels(t, stage) {
    for (const label of edit.labels ?? []) {
      const alpha = Math.min(fadeIn(t, label.from, label.from + 0.6), 1 - fadeIn(t, label.to - 0.6, label.to));
      if (alpha <= 0.001) continue;
      const s = label.stage, [ax, ay] = label.at ?? anchors[s];
      const p = world([ax, ay, 0]).add(new THREE.Vector3(0, stage.lift[s] + silicon.lift(label.height ?? 1), 0));
      const v = p.clone().project(camera);
      if (v.z > 1 || Math.abs(v.x) > 1.2 || Math.abs(v.y) > 1.2) continue;
      const x = (v.x + 1) / 2 * W, y = (1 - v.y) / 2 * H;
      const side = label.side ?? 1, reach = 70 * alpha;
      const rise = label.rise ?? 70, ex = x + side * (40 + reach), ey = y - rise;
      const color = stageColor[s];
      ctx.globalAlpha = alpha;
      ctx.strokeStyle = css(color, 0.9);
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(x, y);
      ctx.lineTo(x + side * 40, ey);
      ctx.lineTo(ex, ey);
      ctx.stroke();
      ctx.fillStyle = css(color);
      ctx.beginPath();
      ctx.arc(x, y, 5, 0, 2 * Math.PI);
      ctx.fill();
      ctx.globalAlpha = 1;
      const align = side > 0 ? "left" : "right", tx = ex + side * 12;
      text(label.text, tx, ey + 10, sans(700, 34), css(color), align, alpha);
      text(label.sub, tx, ey + 44, sans(400, 22), "rgba(236,230,216,0.8)", align, alpha);
    }
  }
  // Five slots read from the pipeline registers. A word slides to the next
  // stage on the clock edge that moves it.
  const STAGE_TITLES = ["FETCH", "DECODE", "EXECUTE", "MEMORY", "WRITE BACK"];
  function strip(t, tick) {
    const alpha = Math.max(0, ...[].concat(edit.strip ?? []).map(w =>
      Math.min(fadeIn(t, w.from, w.from + 0.8), 1 - fadeIn(t, w.to - 0.8, w.to))));
    if (alpha <= 0.01) return;
    const cycles = activity.pipeline;
    let k = cycles.findIndex(c => c[0] > tick);
    if (k < 0) k = cycles.length - 1;
    const now = cycles[k], before = cycles[k - 1] ?? [now[0] - 2, -1, -1, -1, -1, -1];
    const edge = before[0], a = smooth(clamp01((tick - edge) / 0.8));
    const slotW = 262, slotH = 62, gap = 22, x0 = (W - 5 * slotW - 4 * gap) / 2, y0 = H - 122;
    const slotX = s => x0 + s * (slotW + gap);
    ctx.globalAlpha = alpha;
    shade(H - 300, H, 0, 0.75);
    for (let s = 0; s < 5; ++s) {
      const c = stageColor[s], busy = now[1 + s] >= 0;
      text(STAGE_TITLES[s], slotX(s) + 4, y0 - 14, sans(700, 19), css(c, busy ? 1 : 0.55), "left", alpha);
      ctx.globalAlpha = alpha;
      rounded(slotX(s), y0, slotW, slotH, 10);
      ctx.fillStyle = "rgba(8,10,14,0.55)";
      ctx.fill();
      ctx.strokeStyle = css(c, busy ? 0.85 : 0.3);
      ctx.lineWidth = busy ? 2.5 : 1.5;
      ctx.stroke();
      if (s < 4) {
        const cx = slotX(s) + slotW + gap / 2, cy = y0 + slotH / 2;
        ctx.strokeStyle = "rgba(236,230,216,0.35)";
        ctx.lineWidth = 2;
        ctx.beginPath();
        ctx.moveTo(cx - 4, cy - 7);
        ctx.lineTo(cx + 3, cy);
        ctx.lineTo(cx - 4, cy + 7);
        ctx.stroke();
      }
    }
    const absolute = activity.from + now[0];
    function pill(pc, position, colorFrom, colorTo, opacity, scale = 1) {
      if (opacity <= 0.01) return;
      const color = mixed(stageColor[colorFrom], stageColor[colorTo], clamp01(position - colorFrom));
      const w = (slotW - 14) * scale, h = (slotH - 14) * scale;
      const x = x0 + position * (slotW + gap) + (slotW - w) / 2, y = y0 + (slotH - h) / 2;
      ctx.globalAlpha = alpha * opacity;
      rounded(x, y, w, h, 8);
      ctx.fillStyle = css(color, 0.92);
      ctx.fill();
      ctx.globalAlpha = 1;
      const asm = asmAt(pc, absolute);
      text(asm ?? hex(pc), x + w / 2, y + h / 2 + 8, mono(600, asm ? 22 : 19), asm ? "#0b0d10" : "rgba(11,13,16,0.6)",
        "center", alpha * opacity);
    }
    for (let s = 0; s < 5; ++s) {
      const pc = now[1 + s];
      if (pc < 0) continue;
      if (s > 0 && before[s] === pc && before[1 + s] !== pc) pill(pc, s - 1 + a, s - 1, s, 1);
      else if (before[1 + s] === pc) pill(pc, s, s, s, 1);
      else pill(pc, s - 0.35 * (1 - a), s, s, a, 0.85 + 0.15 * a);
    }
    for (let s = 0; s < 5; ++s) {
      const pc = before[1 + s];
      if (pc < 0 || now[1 + s] === pc || (s < 4 && now[2 + s] === pc)) continue;
      // A finished word leaves to the right; a discarded one fades in place.
      if (s === 4) pill(pc, 4 + 0.45 * a, 4, 4, 1 - a);
      else pill(pc, s, s, s, (1 - a) * 0.8, 1 - 0.15 * a);
    }
    // Committed results rise out of write back.
    for (const r of activity.retirements) {
      const age = tick - r.at;
      if (age < 0 || age > 2.4 || !r.write || !r.rd) continue;
      const rise = smooth(clamp01(age / 2.4));
      const value = Math.abs(r.data | 0) < 1e5 ? String(r.data | 0) : hex(r.data);
      text("r" + r.rd + " ← " + value, slotX(4) + slotW, y0 - 50 - 40 * rise, mono(700, 34),
        css(stageColor[4]), "right", alpha * (1 - rise * rise));
    }
    // The heartbeat: a pulse on every rising edge, and the cycle count.
    const beat = Math.exp(-Math.max(0, tick - edge) * 2.2);
    ctx.globalAlpha = alpha;
    ctx.fillStyle = "rgba(243,196,122," + (0.25 + 0.75 * beat) + ")";
    ctx.beginPath();
    ctx.arc(x0 - 46, y0 + slotH / 2, 7 + 6 * beat, 0, 2 * Math.PI);
    ctx.fill();
    ctx.globalAlpha = 1;
    text("CYCLE " + String(Math.floor(absolute / 2)).padStart(3, "0"), x0 - 72, y0 + slotH / 2 + 9, mono(500, 24),
      "rgba(236,230,216,0.85)", "right", alpha);
  }
  function hud(t, tick, stage) {
    const ink = "#ece6d8", dim = "rgba(236,230,216,0.6)", accent = "#f3c47a";
    shade(0, 260, 0.5, 0);
    shade(H - 240, H, 0, 0.65);
    for (const title of edit.titles ?? []) {
      const alpha = Math.min(fadeIn(t, title.from, title.from + 1.1), 1 - fadeIn(t, title.to - 1, title.to));
      text(title.text, 96, 140, sans(600, 58), ink, "left", alpha);
      text(title.sub, 98, 192, sans(400, 26), dim, "left", alpha);
    }
    const readouts = edit.readouts;
    const live = readouts ? Math.min(fadeIn(t, readouts.from, readouts.from + 0.8),
      1 - fadeIn(t, readouts.to - 0.8, readouts.to)) : 0;
    if (live > 0.01) {
      const reset = readout("reset", tick);
      text("CYCLE " + String(Math.floor((activity.from + tick) / 2)).padStart(4, "0") + (reset ? "   RESET" : ""), 96, H - 150,
        mono(500, 26), reset ? accent : ink, "left", live);
      text("FETCH " + hex(readout("imem_req_addr", tick)), 96, H - 112, mono(500, 26), dim, "left", live);
      const r = lastRetire(tick);
      if (r) {
        const program = (edit.programs ?? []).find(p => r.at + activity.from >= p.from && r.at + activity.from < p.to);
        const asm = program?.asm[String(r.pc)] ?? "";
        const fresh = Math.exp(-2 * (tick - r.at) / Math.max(1, edit.glow.captionTicks)) > 0.2;
        text("RETIRE " + hex(r.pc) + "  " + asm, 96, H - 74, mono(500, 26), ink, "left", live);
        if (r.write && r.rd) text("r" + r.rd + " ← " + (r.data | 0), W - 96, H - 74, mono(600, 44),
          fresh ? accent : ink, "right", live);
      }
      (edit.credits ?? []).forEach((line, i) => text(line, W - 96, 64 + 28 * i, sans(400, 20), dim, "right", live));
    }
    labels(t, stage);
    strip(t, tick);
    for (const caption of edit.captions ?? []) {
      const alpha = Math.min(fadeIn(t, caption.from, caption.from + 0.5), 1 - fadeIn(t, caption.to - 0.5, caption.to));
      text(caption.text, W / 2, edit.captionY ?? 196, sans(500, 34), ink, "center", alpha);
    }
  }

  window.circuitClip = { count, fps, canvas: output, render, silicon, camera };
  if (params.has("export")) return;

  // ---- Director ------------------------------------------------------------
  // Space plays. Arrows step (Shift: one second). C toggles a free camera:
  // drag to look, WASD to fly, Q/E down/up, scroll for speed. K records a
  // camera key at the current time into the panel, ready to paste into a shot.
  const panel = document.getElementById("director");
  panel.hidden = false;
  const status = panel.querySelector("output"), log = panel.querySelector("textarea");
  let frame = params.has("t") ? Math.round(Number(params.get("t")) * fps) : 0;
  let playing = !params.has("pause"), start = performance.now() - frame * 1000 / fps, speed = 4;
  const held = new Set();
  function seek(next) {
    frame = Math.max(0, Math.min(count - 1, next));
    start = performance.now() - frame * 1000 / fps;
  }
  function grab() {
    free.pos.copy(camera.position);
    const e = new THREE.Euler().setFromQuaternion(camera.quaternion, "YXZ");
    free.yaw = e.y;
    free.pitch = e.x;
    free.fov = camera.fov;
  }
  addEventListener("keydown", e => {
    if (e.target === log) return;
    held.add(e.code);
    if (e.code === "Space") { playing = !playing; seek(frame); e.preventDefault(); }
    if (e.code === "ArrowRight") seek(frame + (e.shiftKey ? fps : 1));
    if (e.code === "ArrowLeft") seek(frame - (e.shiftKey ? fps : 1));
    if (e.code === "Home") seek(0);
    if (e.code === "KeyH") panel.classList.toggle("collapsed");
    if (e.code === "KeyC") { if (!free.on) grab(); free.on = !free.on; }
    if (e.code === "KeyK") {
      const look = camera.position.clone().add(camera.getWorldDirection(new THREE.Vector3())
        .multiplyScalar(Math.max(2, Math.abs(camera.position.y) * 1.5)));
      const key = { t: +last.t.toFixed(2), pos: layout3(camera.position), look: layout3(look),
        fov: +camera.fov.toFixed(1), spacing: +last.spacing.toFixed(2) };
      log.value += JSON.stringify(key) + ",\n";
      navigator.clipboard?.writeText(JSON.stringify(key)).catch(() => {});
    }
  });
  addEventListener("keyup", e => held.delete(e.code));
  addEventListener("wheel", e => { speed = Math.min(200, Math.max(0.2, speed * Math.exp(-e.deltaY * 0.002))); });
  let drag;
  output.addEventListener("pointerdown", e => { drag = [e.clientX, e.clientY]; output.setPointerCapture(e.pointerId); });
  output.addEventListener("pointerup", () => { drag = null; });
  output.addEventListener("pointermove", e => {
    if (!drag || !free.on) return;
    free.yaw -= (e.clientX - drag[0]) * 0.004;
    free.pitch = Math.max(-1.55, Math.min(1.55, free.pitch - (e.clientY - drag[1]) * 0.004));
    drag = [e.clientX, e.clientY];
  });
  let previous = performance.now();
  function loop(now) {
    const dt = Math.min(0.1, (now - previous) / 1000);
    previous = now;
    if (free.on) {
      const forward = new THREE.Vector3(-Math.sin(free.yaw), 0, -Math.cos(free.yaw));
      const right = new THREE.Vector3(-forward.z, 0, forward.x);
      const move = new THREE.Vector3();
      if (held.has("KeyW")) move.add(forward);
      if (held.has("KeyS")) move.sub(forward);
      if (held.has("KeyD")) move.add(right);
      if (held.has("KeyA")) move.sub(right);
      if (held.has("KeyE")) move.y += 1;
      if (held.has("KeyQ")) move.y -= 1;
      free.pos.addScaledVector(move, speed * dt * (held.has("ShiftLeft") ? 4 : 1));
    }
    if (playing) frame = Math.floor((now - start) * fps / 1000) % count;
    render(frame);
    status.textContent = `t ${last.t.toFixed(2)} s · tick ${last.tick.toFixed(1)} · frame ${frame}/${count}` +
      (free.on ? ` · free camera ${layout3(camera.position).join(", ")} · speed ${speed.toFixed(1)}` : "") +
      (playing ? "" : " · paused");
    requestAnimationFrame(loop);
  }
  requestAnimationFrame(loop);
})().catch(error => {
  document.body.dataset.filmError = error.stack || error.message;
  console.error(error);
});
