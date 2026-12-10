"use strict";

// A lineup film: several chips on a turntable ring, each a camera-facing
// sprite of the viewer's own render of that chip, and a comparison that lifts
// two of them out of the ring side by side. tools/film/build.mjs packs the
// chip bundles, the shot (resolveLineupShot) and the viewer scripts into one
// page. Every frame is a pure function of its index, as in film.js.
//
// Chips that share a bundle share one scene: each sprite repaints the shared
// tables for its own view before it renders, and a sprite renders again only
// when its view changes.
(async () => {
  const params = new URLSearchParams(location.hash.slice(1));
  const embedded = id => JSON.parse(document.getElementById(id).textContent);
  const edit = resolveLineupShot(embedded("film-defaults"), embedded("film-edit"));
  const W = edit.width, H = edit.height, fps = edit.fps;
  const count = Math.round(edit.duration * fps);
  const u = H / 1080;
  const S = Math.min(1024, H);   // sprite render size

  const renderer = new THREE.WebGLRenderer({ antialias: false });
  renderer.setPixelRatio(1);
  renderer.setSize(S, S, false);

  // ---- Chips -----------------------------------------------------------------
  const sets = [];
  async function dieSet(index) {
    if (sets[index]) return sets[index];
    const [def, ...lefs] = await unpackEmbedded("film-geometry-" + index);
    const layout = parseLayout(def, lefs, true);
    const model = sceneModel(layout);
    const tables = ownerTables(model);
    const scenes = modeScenes(model, tables, { renderer, look: edit.look, width: S, height: S, bloom: edit.bloom });
    const groups = subsystemGroups(layout, netlistGraph(layout), SUBSYSTEMS);
    const [x0, y0, x1, y1] = layout.die;
    const set = { layout, model, tables, scenes, groups, stats: chipStats(layout, groups),
      layers: subsystemLayers(groups), silicon: scenes.get("stack").silicon,
      patch: densestPatches(layout, cell => groups.cells[cell], 8, [(x0 + x1) / 2, (y0 + y1) / 2]) };
    sets[index] = set;
    return set;
  }
  const chips = [];
  for (const chip of edit.chips) {
    const set = await dieSet(chip.bundle);
    const canvas = document.createElement("canvas");
    canvas.width = canvas.height = S;
    chips.push({ ...chip, set, canvas, keys: cameraPath(edit.views[chip.id] ?? []), drawn: "", camera:
      new THREE.PerspectiveCamera(34, 1, 0.05, 8000) });
  }
  const byId = new Map(chips.map(c => [c.id, c]));
  const ring = cameraPath(edit.ring);

  // A chip's view at t: mode (with its dissolve), camera and subsystem state.
  function viewAt(chip, t) {
    const k = chip.keys, base = chip.view;
    return { ...filmModeAt(k.keys, t, base.mode),
      azimuth: k.scalar("azimuth", t, base.azimuth), elevation: k.scalar("elevation", t, base.elevation),
      distance: k.scalar("distance", t, base.distance), explode: k.scalar("explode", t, 0),
      emphasis: k.scalar("emphasis", t, 0), select: k.scalar("select", t, 0),
      redactName: k.scalar("redactName", t, chip.redact.includes("name") ? 1 : 0),
      redactStats: k.scalar("redactStats", t, chip.redact.includes("stats") ? 1 : 0),
      redactFps: k.scalar("redactFps", t, chip.redact.includes("fps") ? 1 : 0) };
  }
  const highlightOf = chip => edit.compare && edit.compare.chips[1] === chip.id ? highlight : null;

  // Render one chip's view into its sprite, as the viewer draws that mode.
  function renderChip(chip, view) {
    const { set, camera } = chip;
    const { layout, model, tables, scenes, silicon } = set;
    const [x0, y0, x1, y1] = layout.die, span = model.stack.size;
    const tower = Math.max(...set.layers) * span * SUBSYSTEM_LAYER * clamp01(view.explode);
    const look = [(x0 + x1) / 2, (y0 + y1) / 2, tower / 2];
    const eye = poseEye({ look, distance: span * view.distance, azimuth: view.azimuth, elevation: view.elevation });
    camera.position.set(...model.stack.world(...eye));
    const target = new THREE.Vector3(...model.stack.world(...look));
    const pitch = Math.abs(target.clone().sub(camera.position).normalize().y);
    camera.up.set(0, 1 - pitch * pitch, -pitch * pitch).normalize();
    camera.lookAt(target);
    fitClipPlanes(camera, { halfWidth: (x1 - x0) / 2, halfDepth: (y1 - y0) / 2,
      top: model.stack.liftY(model.stack.top, 1) + tower + 1 });
    const emphasis = view.emphasis > 0 && highlightOf(chip) ? { groups: highlightOf(chip), amount: view.emphasis } : null;
    const key = JSON.stringify([view.name, view.from, view.mix, view.azimuth, view.elevation, view.distance,
      view.explode, emphasis?.amount].map(v => typeof v === "number" ? +v.toFixed(4) : v));
    if (key !== chip.drawn) {
      chip.drawn = key;
      silicon.update(camera, 1, undefined, undefined, 1e3);
      const g = chip.canvas.getContext("2d");
      g.clearRect(0, 0, S, S);
      const passes = view.from ? [[view.from, 1], [view.name, view.mix]] : [[view.name, 1]];
      set.signals ??= signalViews(model, tables);
      for (const [pass, alpha] of passes) {
        const mode = scenes.get(pass);
        applyModeFinish(pass, silicon.uniforms);
        const options = { explode: view.explode, emphasis, live: 0 };
        if (VIEWER_MODES[pass].signals) set.signals.paint(pass, options);
        else { clearStack(tables, silicon.uniforms); paintLogic(tables, null, 0, {}); }
        set.signals.pulses(silicon.scene, VIEWER_MODES[pass].signals ? pass : "", options);
        if (mode.silicon !== silicon) mode.view({ scale: 1, wafer: 1 }, camera);
        mode.render(camera, { strength: 1, fade: 1, haze: 1, seed: 0 });
        g.globalAlpha = alpha;
        g.drawImage(renderer.domElement, 0, 0, S, S);
      }
      g.globalAlpha = 1;
    }
    // The sprite keeps only the die and what rises from it: clip to the hull of
    // the die's box as this camera sees it.
    const corners = [];
    for (const [x, y] of [[x0, y0], [x1, y0], [x1, y1], [x0, y1]])
      for (const h of [-0.5, model.stack.liftY(model.stack.top, 1) + tower])
        corners.push(new THREE.Vector3(...model.stack.world(x, y, h)).project(camera));
    chip.hull = convexHull(corners.map(p => [(p.x + 1) / 2, (1 - p.y) / 2]));
    // The die slab alone sets the sprite's scale, so a chip's drawn size is
    // its die's, however high its subsystems rise.
    const slab = corners.filter((_, i) => i % 2 === 0).map(p => [(p.x + 1) / 2, (1 - p.y) / 2]);
    const xs = slab.map(p => p[0]), ys = slab.map(p => p[1]);
    chip.slab = { cx: (Math.min(...xs) + Math.max(...xs)) / 2, cy: (Math.min(...ys) + Math.max(...ys)) / 2,
      extent: Math.max(Math.max(...xs) - Math.min(...xs), Math.max(...ys) - Math.min(...ys)) };
    return { emphasis };
  }
  function convexHull(points) {
    const p = points.slice().sort((a, b) => a[0] - b[0] || a[1] - b[1]);
    const cross = (o, a, b) => (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
    const half = list => {
      const out = [];
      for (const q of list) {
        while (out.length >= 2 && cross(out[out.length - 2], out[out.length - 1], q) <= 0) out.pop();
        out.push(q);
      }
      return out.slice(0, -1);
    };
    return [...half(p), ...half(p.reverse())];
  }
  // Where a layout point on a chip's subsystem layer lands in its sprite (0–1).
  function spritePoint(chip, [x, y], group, explode) {
    const { model } = chip.set;
    const rise = (chip.set.layers[group] ?? 0) * model.stack.size * SUBSYSTEM_LAYER * clamp01(explode);
    const p = new THREE.Vector3(...model.stack.world(x, y, 0)).add(new THREE.Vector3(0, rise + chip.set.silicon.lift(1), 0))
      .project(chip.camera);
    return [(p.x + 1) / 2, (1 - p.y) / 2];
  }

  // ---- Comparison figures -----------------------------------------------------
  const pair = edit.compare?.chips.map(id => byId.get(id));
  const deltas = pair ? subsystemDeltas(pair[0].set.stats, pair[1].set.stats) : [];
  const highlight = !edit.compare ? null : edit.compare.highlight === "auto"
    ? (improvedSubsystem(deltas) ? [improvedSubsystem(deltas).id] : null) : edit.compare.highlight;
  const signed = n => (n > 0 ? "+" : n < 0 ? "−" : "±") + Math.abs(n).toLocaleString("en-US");
  // A chip's die: measured, or the simulated size its shot gives (µm).
  const dieOf = chip => chip.die ?? (([x0, y0, x1, y1]) => [x1 - x0, y1 - y0])(chip.set.layout.die);
  const spanOf = chip => Math.max(...dieOf(chip));
  const largest = Math.max(...chips.map(spanOf));
  const statsLine = chip => chip.set.stats.cells.toLocaleString("en-US") + " CELLS  ·  " +
    (dieOf(chip)[0] * dieOf(chip)[1] / 1e6).toFixed(2) + " MM²";
  // Screen position of a sprite point (0–1) for a chip drawn in `rect`: the
  // rect's size is the die's on screen.
  // The pair keeps the sides it had on the turntable when it lifted out, so
  // the two sprites never cross on their way to the comparison.
  const lifting = edit.ring.find(k => (k.compare ?? 0) > 0)?.t ?? 0;
  const ringX = chip => Math.sin((ring.scalar("spin", lifting, 0) + 360 * chips.indexOf(chip) / chips.length) * Math.PI / 180);
  const sideOf = !pair ? [] : ringX(pair[0]) <= ringX(pair[1]) ? [0, 1] : [1, 0];
  const toScreen = (chip, rect, [sx, sy]) => {
    const k = rect.size / chip.slab.extent;
    return [rect.x + (sx - chip.slab.cx) * k, rect.y + (sy - chip.slab.cy) * k];
  };

  // ---- Frame -------------------------------------------------------------------
  const output = document.getElementById("film");
  output.width = W;
  output.height = H;
  const ctx = output.getContext("2d");
  const ringCamera = new THREE.PerspectiveCamera(30, W / H, 0.1, 100);
  // The backdrop is the viewer's own scene background, so a sprite's edge
  // never shows where its render meets the page.
  const backdrop = "#" + chips[0].set.scenes.get("die").silicon.scene.background.getHexString();

  function render(frame) {
    const t = frame / fps;
    const spin = ring.scalar("spin", t, 0), radius = ring.scalar("radius", t, 2.7);
    const tilt = ring.scalar("tilt", t, 24), distance = ring.scalar("distance", t, 9);
    const scale = ring.scalar("scale", t, 2.2), lift = ring.scalar("lift", t, 0.7);
    const compare = smoother(clamp01(ring.scalar("compare", t, 0)));
    const cardRing = ring.scalar("card", t, 0.42);   // card size in the ring (1 = comparison)
    ringCamera.position.set(0, distance * Math.sin(tilt * Math.PI / 180), distance * Math.cos(tilt * Math.PI / 180));
    ringCamera.lookAt(0, -lift, 0);
    ringCamera.updateMatrixWorld();
    ctx.fillStyle = backdrop;
    ctx.fillRect(0, 0, W, H);

    // Ring placement: the sprite's centre and its on-screen size.
    const placed = chips.map((chip, i) => {
      const view = viewAt(chip, t);
      const angle = (spin + 360 * i / chips.length) * Math.PI / 180;
      const centre = new THREE.Vector3(radius * Math.sin(angle), 0, radius * Math.cos(angle));
      const depth = centre.clone().applyMatrix4(ringCamera.matrixWorldInverse).z;
      const p = centre.clone().project(ringCamera), q = centre.clone().add(new THREE.Vector3(0, 1, 0)).project(ringCamera);
      const size = Math.abs(q.y - p.y) / 2 * H * scale;
      // Front chips are lit; ones behind the turntable's axis fall back.
      const front = clamp01((Math.cos(angle) + 1) / 2);
      const slot = edit.compare?.chips.indexOf(chip.id) ?? -1;
      const lifted = slot >= 0 ? compare : 0;
      // Dies keep their true relative sizes: in the ring against the largest
      // chip, side by side against the larger of the pair.
      const ringRect = { x: (p.x + 1) / 2 * W, y: (1 - p.y) / 2 * H,
        size: size * (1 + 0.08 * view.select) * spanOf(chip) / largest };
      const pairLargest = pair ? Math.max(...pair.map(spanOf)) : largest;
      const compareRect = { x: W * (sideOf[slot] === 0 ? 0.29 : 0.71), y: H * 0.44, size: H * 0.6 * spanOf(chip) / pairLargest };
      const rect = Object.fromEntries(["x", "y", "size"].map(k => [k, ringRect[k] + (compareRect[k] - ringRect[k]) * lifted]));
      const alpha = slot >= 0 ? 1 : 1 - compare;
      const light = Math.max(0.3 + 0.7 * front, view.select, lifted);
      return { chip, view, rect, depth: depth + 100 * lifted, alpha, light, lifted };
    });
    placed.sort((a, b) => a.depth - b.depth);
    // Back to front: each sprite, then its card (name and measured stats).
    for (const item of placed) {
      const { chip, view, rect, alpha, light, lifted } = item;
      if (alpha <= 0.002) continue;
      item.render = renderChip(chip, view);
      const k = rect.size / chip.slab.extent;   // sprite px on screen
      ctx.save();
      ctx.globalAlpha = alpha;
      ctx.filter = light < 0.999 ? "brightness(" + light.toFixed(3) + ")" : "none";
      ctx.beginPath();
      chip.hull.map(h => toScreen(chip, rect, h)).forEach(([hx, hy], i) => ctx[i ? "lineTo" : "moveTo"](hx, hy));
      ctx.closePath();
      ctx.clip();
      const [ox, oy] = toScreen(chip, rect, [0, 0]);
      ctx.drawImage(chip.canvas, ox, oy, k, k);
      ctx.restore();
      // Card, centred under the die: the measured stats, then the name and
      // the frame rate in green. Its size follows the shot (ring or
      // comparison), never the die, and each field pixelates on its own.
      const hull = chip.hull.map(h => toScreen(chip, rect, h));
      const centre = (Math.min(...hull.map(h => h[0])) + Math.max(...hull.map(h => h[0]))) / 2;
      const bottom = Math.max(...hull.map(h => h[1]));
      const size = 76 * (cardRing + (1 - cardRing) * lifted);
      // A clear margin under the die, then the tag row, then the name row.
      const ck = size / 76, tagScale = Math.max(0.5, ck);
      const cardY = bottom + 22 * u * Math.max(0.6, ck) + TBT_TAG_RISE * tagScale * u;
      const shown = alpha * Math.min(1, light * 1.15);
      const name = chip.name.toUpperCase(), rate = chip.fps ? chip.fps.toFixed(1) + " FPS" : "";
      ctx.save();
      ctx.font = TBT_DISPLAY(size * u);
      const nameWidth = ctx.measureText(name).width, rateWidth = rate ? ctx.measureText(rate).width : 0;
      ctx.restore();
      const gap = rate ? 22 * u * ck : 0, start = centre - (nameWidth + gap + rateWidth) / 2;
      drawTbtTag(ctx, { x: centre, y: cardY, side: 0, text: statsLine(chip), alpha: shown, u, scale: tagScale,
        redact: view.redactStats });
      drawTbtWord(ctx, { x: start, y: cardY, side: 1, text: name, u, size, alpha: shown, redact: view.redactName,
        color: Array.isArray(chip.color) ? new THREE.Color(...chip.color).getStyle() : chip.color });
      if (rate) drawTbtWord(ctx, { x: start + nameWidth + gap, y: cardY, side: 1, text: rate, color: TBT.green, u,
        size, alpha: shown, redact: view.redactFps });
    }
    // The improved subsystem on the second chip of a comparison: a redline
    // from its layer to the margin, with its measured change.
    const callout = clamp01(ring.scalar("callout", t, 0));
    if (pair && highlight && callout > 0) {
      const item = placed.find(p => p.chip === pair[1]);
      const group = pair[1].set.groups.ids.indexOf(highlight[0]);
      const wanted = new Set(highlight.map(id => pair[1].set.groups.ids.indexOf(id)));
      const { at } = pair[1].set.patch(k => wanted.has(k));
      const [sx, sy] = spritePoint(pair[1], at, group, item.view.explode);
      const [px, py] = toScreen(pair[1], item.rect, [sx, sy]);
      // The callout runs to the outer margin on the improved chip's side.
      const out = sideOf[1] === 0 ? -1 : 1, edge = x => out > 0 ? x : W - x;
      const margin = edge(W * 0.95 - 10 * u), ey = Math.max(150 * u, py - 150 * u);
      const words = smoother(clamp01((callout - 0.35) / 0.65));
      drawRedline(ctx, { from: [px, py], to: [edge(W * 0.88), ey], side: out, draw: smoother(clamp01(callout / 0.6)), u });
      const change = highlight.reduce((n, id) => n + (deltas.find(d => d.id === id)?.cells ?? 0), 0);
      const label = SUBSYSTEMS.groups.find(g => g.id === highlight[0]).label;
      drawTbtLabel(ctx, { x: margin, y: ey, side: -out, tag: signed(change) + " CELLS", name: label.toUpperCase(),
        color: new THREE.Color(...pair[1].set.groups.colors[group]).getStyle(), u, size: 64, alpha: words });
    }
    const fade = clamp01(ring.scalar("fade", t, 1));
    if (fade < 1) {
      ctx.fillStyle = "rgba(0,0,0," + (1 - fade) + ")";
      ctx.fillRect(0, 0, W, H);
    }
  }

  if (document.fonts?.load) await Promise.all(["900 34px Archivo", "600 20px 'JetBrains Mono'"]
    .map(f => document.fonts.load(f).catch(() => {})));
  publishClip({ count, fps, canvas: output, render });
  if (params.has("export")) return;
  // Preview: Space plays, arrows step (Shift: one second), Home rewinds.
  const loop = frameLoop(() => {});
  const clip = transport(loop, count, fps, () => {});
  clip.seek(params.has("t") ? Math.round(Number(params.get("t")) * fps) : 0);
  if (!params.has("pause")) clip.play(true);
  addEventListener("keydown", e => {
    if (e.code === "Space") { clip.toggle(true); e.preventDefault(); }
    if (e.code === "ArrowRight") clip.seek(clip.frame + (e.shiftKey ? fps : 1));
    if (e.code === "ArrowLeft") clip.seek(clip.frame - (e.shiftKey ? fps : 1));
    if (e.code === "Home") clip.seek(0);
  });
  loop.animate(() => { render(clip.frame); return true; });
})().catch(error => {
  document.body.dataset.filmError = error.stack || error.message;
  console.error(error);
});
