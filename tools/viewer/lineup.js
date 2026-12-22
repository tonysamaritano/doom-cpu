"use strict";

// A lineup film: chips in a row or on a turntable, each a sprite of the
// viewer's own render. Two selected chips can move into a comparison. tools/film/build.mjs packs the
// chip bundles, the shot (resolveLineupShot) and the viewer scripts into one
// page. Every frame is a pure function of its index, as in film.js.
//
// Chips that share a bundle share one scene: each sprite repaints the shared
// tables for its own view before it renders, and a sprite renders again only
// when its view changes.
(async () => {
  const params = new URLSearchParams(location.hash.slice(1));
  const embedded = (id) => JSON.parse(document.getElementById(id).textContent);
  const edit = resolveLineupShot(embedded("film-defaults"), embedded("film-edit"));
  const W = edit.width,
    H = edit.height,
    fps = edit.fps;
  const count = Math.round(edit.duration * fps);
  const u = H / 1080;

  const renderer = new THREE.WebGLRenderer({ antialias: false });
  renderer.setPixelRatio(1);
  renderer.setSize(64, 64, false); // each chip resizes it to its window

  // ---- Chips -----------------------------------------------------------------
  const sets = [];
  async function dieSet(index) {
    if (sets[index]) return sets[index];
    const [def, ...lefs] = await unpackEmbedded("film-geometry-" + index);
    const layout = parseLayout(def, lefs, true);
    const model = sceneModel(layout);
    const tables = ownerTables(model);
    const scenes = modeScenes(model, tables, {
      renderer,
      look: edit.look,
      width: 64,
      height: 64,
      bloom: edit.bloom,
    });
    const groups = subsystemGroups(layout, netlistGraph(layout), SUBSYSTEMS);
    const [x0, y0, x1, y1] = layout.die;
    const set = {
      layout,
      model,
      tables,
      scenes,
      groups,
      stats: chipStats(layout, groups),
      layers: subsystemLayers(groups),
      silicon: scenes.get("stack").silicon,
      patch: densestPatches(layout, (cell) => groups.cells[cell], 8, [
        (x0 + x1) / 2,
        (y0 + y1) / 2,
      ]),
    };
    // The logic core: where the non-structural subsystems sit (cell centres,
    // trimmed of stragglers), for views that focus past the pad ring.
    const trim = (v, q) =>
      v.sort((a, b) => a - b)[Math.min(v.length - 1, Math.floor(q * v.length))];
    const boxOf = (keep) => {
      const xs = [],
        ys = [];
      layout.cells.forEach(([, , x, y, w, h], cell) => {
        const g = groups.cells[cell];
        if (g == null || g < 0 || !keep(groups.ids[g])) return;
        xs.push(x + w / 2);
        ys.push(y + h / 2);
      });
      return xs.length ? [trim(xs, 0.03), trim(ys, 0.03), trim(xs, 0.97), trim(ys, 0.97)] : null;
    };
    set.core = boxOf((id) => !STRUCTURAL_SUBSYSTEMS.has(id)) ?? layout.die;
    set.boxOf = (ids) => boxOf((id) => ids.includes(id));
    sets[index] = set;
    return set;
  }
  const chips = [];
  for (const chip of edit.chips) {
    const set = await dieSet(chip.bundle);
    const canvas = document.createElement("canvas");
    canvas.width = canvas.height = 64;
    chips.push({
      ...chip,
      set,
      canvas,
      keys: cameraPath(edit.views[chip.id] ?? []),
      drawn: "",
      camera: new THREE.PerspectiveCamera(34, 1, 0.05, 8000),
    });
  }
  const byId = new Map(chips.map((c) => [c.id, c]));
  const ring = cameraPath(edit.ring);
  // Ring and chip-view values at t, defaulting as declared in shot-keys.js.
  const ringValue = (name, t) => ring.scalar(name, t, keyDefault(LINEUP_RING_KEYS, name));

  // A chip's view at t: mode (with its dissolve), camera and subsystem state.
  function viewAt(chip, t) {
    const k = chip.keys,
      base = chip.view;
    return {
      ...filmModeAt(k.keys, t, base.mode),
      azimuth: k.scalar("azimuth", t, base.azimuth),
      elevation: k.scalar("elevation", t, base.elevation),
      distance: k.scalar("distance", t, base.distance),
      explode: k.scalar("explode", t, keyDefault(LINEUP_VIEW_KEYS, "explode")),
      emphasis: k.scalar("emphasis", t, keyDefault(LINEUP_VIEW_KEYS, "emphasis")),
      select: k.scalar("select", t, keyDefault(LINEUP_VIEW_KEYS, "select")),
      redactName: k.scalar("redactName", t, chip.redact.includes("name") ? 1 : 0),
      redactStats: k.scalar("redactStats", t, chip.redact.includes("stats") ? 1 : 0),
      redactFps: k.scalar("redactFps", t, chip.redact.includes("fps") ? 1 : 0),
      ...Object.fromEntries(
        ["stage", "stageX", "stageY", "stageSize", "opacity", "card", "rate", "focus", "aim"].map(
          (name) => [name, k.scalar(name, t, keyDefault(LINEUP_VIEW_KEYS, name))],
        ),
      ),
    };
  }
  // Both chips of a comparison take the emphasis, so the rest of each steps
  // back alike and only what the second chip added stands out.
  const highlightOf = (chip) => (edit.compare?.chips.includes(chip.id) ? highlight : null);

  // Frame the die in the chip camera and measure where the same view puts
  // its outline. The outline includes the package in Die mode.
  function frameChip(chip, view) {
    const { set, camera } = chip;
    const { layout, model } = set;
    const die = layout.die,
      span = model.stack.size;
    const pkg = view.name === "die" || view.from === "die" ? model.package : null;
    const margin = pkg?.margin ?? 0;
    const dieBox = [die[0] - margin, die[1] - margin, die[2] + margin, die[3] + margin];
    const packageBottom = pkg?.bottom ?? -0.5;
    const tower = Math.max(...set.layers) * span * SUBSYSTEM_LAYER * clamp01(view.explode);
    // `focus` frames the logic core instead of the whole die; the sprite then
    // holds that region, and its on-screen size follows the region's slab.
    // `aim` then moves the framing onto the highlighted subsystem, at the
    // height its layer has risen to.
    const focus = smoother(clamp01(view.focus));
    const lit = highlightOf(chip),
      litBox = view.aim > 0 && lit && set.boxOf(lit);
    const aim = litBox ? smoother(clamp01(view.aim)) : 0;
    const core = die.map((v, i) => v + (set.core[i] - v) * focus);
    const [x0, y0, x1, y1] = aim ? core.map((v, i) => v + (litBox[i] - v) * aim) : core;
    const regionSpan = Math.max(x1 - x0, y1 - y0) / Math.max(die[2] - die[0], die[3] - die[1]);
    const top = model.stack.liftY(model.stack.top, 1) + tower;
    const litLayer = lit ? (set.layers[set.groups.ids.indexOf(lit[0])] ?? 0) : 0;
    const litHeight =
      model.stack.liftY(model.stack.top, 1) +
      litLayer * span * SUBSYSTEM_LAYER * clamp01(view.explode);
    const floor = -0.5 + (litHeight - -0.5) * aim;
    const look = [(x0 + x1) / 2, (y0 + y1) / 2, tower / 2 + (litHeight - tower / 2) * aim];
    // The framed box as this camera sees it, in clip space: the die (or core,
    // or highlighted block) from its floor to the top of the tower.
    const cornersOf = ([left, bottom, right, upper], low, high) =>
      [
        [left, bottom],
        [right, bottom],
        [right, upper],
        [left, upper],
      ].flatMap(([x, y]) =>
        [low, high].map((h) => new THREE.Vector3(...model.stack.world(x, y, h))),
      );
    const frameBox = cornersOf([x0, y0, x1, y1], floor, top + (litHeight + 1 - top) * aim);
    const outline = cornersOf(dieBox, packageBottom, Math.max(top, pkg?.top ?? 0));
    // A dissolve retains the package silhouette while the outgoing pass is
    // visible. Ease the camera's fit as the package appears or disappears.
    const packageWeight = pkg ? (view.name === "die" ? view.mix : 1 - view.mix) : 0;
    const fitBox = pkg
      ? frameBox.concat(
          cornersOf(
            die.map((v, i) => v + (dieBox[i] - v) * packageWeight),
            -0.5 + (packageBottom + 0.5) * packageWeight,
            top + Math.max(0, pkg.top - top) * packageWeight,
          ),
        )
      : frameBox;
    // A tilted die's near corner can leave the sprite: back the camera off
    // until the whole box fits. The sprite's on-screen size follows the die
    // slab, so this changes only perspective, never the framing.
    let distance = span * regionSpan * view.distance;
    for (let pass = 0; pass < 6; ++pass) {
      const eye = poseEye({ look, distance, azimuth: view.azimuth, elevation: view.elevation });
      aimCamera(
        camera,
        new THREE.Vector3(...model.stack.world(...eye)),
        new THREE.Vector3(...model.stack.world(...look)),
      );
      fitClipPlanes(camera, {
        halfWidth: (dieBox[2] - dieBox[0]) / 2,
        halfDepth: (dieBox[3] - dieBox[1]) / 2,
        top: Math.max(top + 1, pkg?.top ?? 0),
        bottom: packageBottom,
      });
      const reach = Math.max(
        ...fitBox.map((v) => {
          const p = v.clone().project(camera);
          return Math.max(Math.abs(p.x), Math.abs(p.y));
        }),
      );
      if (reach <= 0.97) break;
      distance *= 1 + (reach - 0.92) * 1.2;
    }
    // The slab of the framed box sets the chip's scale on screen (sprite
    // units, 0–1 across this square camera), so a chip's drawn size is its
    // die's (or its core's, focused), however high its subsystems rise.
    const corners = frameBox.map((v) => v.project(camera));
    const slab = corners.filter((_, i) => i % 2 === 0).map((p) => [(p.x + 1) / 2, (1 - p.y) / 2]);
    const sxs = slab.map((p) => p[0]),
      sys = slab.map((p) => p[1]);
    chip.slab = {
      cx: (Math.min(...sxs) + Math.max(...sxs)) / 2,
      cy: (Math.min(...sys) + Math.max(...sys)) / 2,
      extent: Math.max(Math.max(...sxs) - Math.min(...sxs), Math.max(...sys) - Math.min(...sys)),
    };
    // The chip keeps only the whole die and what rises from it: clip to the
    // hull of the die's box. A focused chip overflows its slab, so the hull
    // runs past the frame; with a corner behind the camera there is no hull.
    const behind = outline.some(
      (v) => v.clone().applyMatrix4(camera.matrixWorldInverse).z >= -camera.near,
    );
    chip.hull = behind
      ? null
      : convexHull(
          outline.map((v) => v.project(camera)).map((p) => [(p.x + 1) / 2, (1 - p.y) / 2]),
        );
  }

  // Render one chip's view into its sprite, as the viewer draws that mode.
  function renderChip(chip, view, rect) {
    const { camera, set } = chip;
    const { model, tables, scenes, silicon } = set;
    const highlighted = highlightOf(chip);
    const emphasis =
      view.emphasis > 0 && highlighted ? { groups: highlighted, amount: view.emphasis } : null;
    // Render only the part of the chip that lands on screen, at screen
    // resolution: the square camera's view is offset to that window, so a
    // chip can fill the frame without blurring or a sprite edge.
    const k = rect.size / chip.slab.extent;
    const screenOf = ([u, v]) => [rect.x + (u - chip.slab.cx) * k, rect.y + (v - chip.slab.cy) * k];
    const outline = chip.hull
      ? chip.hull.map(screenOf)
      : [
          [0, 0],
          [W, H],
        ];
    const left = Math.max(0, Math.floor(Math.min(...outline.map((q) => q[0])))),
      right = Math.min(W, Math.ceil(Math.max(...outline.map((q) => q[0]))));
    const upper = Math.max(0, Math.floor(Math.min(...outline.map((q) => q[1])))),
      lower = Math.min(H, Math.ceil(Math.max(...outline.map((q) => q[1]))));
    if (right - left < 2 || lower - upper < 2) {
      chip.window = null;
      return { emphasis };
    }
    // Sizes step in 32 px so a moving chip seldom resizes the render targets.
    const w = Math.min(W, Math.ceil((right - left) / 32) * 32),
      h = Math.min(H, Math.ceil((lower - upper) / 32) * 32);
    const offset = [chip.slab.cx * k + left - rect.x, chip.slab.cy * k + upper - rect.y];
    chip.window = { x: left, y: upper, w, h };
    const key = JSON.stringify(
      [
        view.name,
        view.from,
        view.mix,
        view.azimuth,
        view.elevation,
        view.distance,
        view.explode,
        emphasis?.amount,
        view.focus,
        view.aim,
        k,
        ...offset,
        w,
        h,
      ].map((v) => (typeof v === "number" ? +v.toFixed(3) : v)),
    );
    if (key !== chip.drawn) {
      chip.drawn = key;
      if (chip.canvas.width !== w || chip.canvas.height !== h) {
        chip.canvas.width = w;
        chip.canvas.height = h;
      }
      const size = renderer.getSize(new THREE.Vector2());
      if (size.x !== w || size.y !== h) renderer.setSize(w, h, false);
      camera.setViewOffset(k, k, offset[0], offset[1], w, h);
      silicon.update(camera, 1, undefined, undefined, 1e3);
      const g = chip.canvas.getContext("2d");
      g.clearRect(0, 0, w, h);
      const passes = view.from
        ? [
            [view.from, 1],
            [view.name, view.mix],
          ]
        : [[view.name, 1]];
      set.signals ??= signalViews(model, tables);
      for (const [pass, alpha] of passes) {
        const mode = scenes.get(pass);
        if (mode.size !== w + "x" + h) {
          mode.resize?.(w, h);
          mode.size = w + "x" + h;
        }
        applyModeFinish(pass, silicon.uniforms);
        const options = { explode: view.explode, emphasis, live: 0 };
        if (VIEWER_MODES[pass].signals) set.signals.paint(pass, options);
        else {
          clearStack(tables, silicon.uniforms);
          paintLogic(tables, null, 0, {});
        }
        set.signals.pulses(silicon.scene, VIEWER_MODES[pass].signals ? pass : "", options);
        if (mode.silicon !== silicon) mode.view({ scale: 1, wafer: 1 }, camera);
        mode.render(camera, { strength: 1, fade: 1, haze: 1, seed: 0 });
        g.globalAlpha = alpha;
        g.drawImage(renderer.domElement, 0, 0, w, h);
      }
      g.globalAlpha = 1;
      // Projections elsewhere (callouts) read the whole square view.
      camera.clearViewOffset();
    }
    return { emphasis };
  }
  function convexHull(points) {
    const p = points.slice().sort((a, b) => a[0] - b[0] || a[1] - b[1]);
    const cross = (o, a, b) => (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
    const half = (list) => {
      const out = [];
      for (const q of list) {
        while (out.length >= 2 && cross(out[out.length - 2], out[out.length - 1], q) <= 0)
          out.pop();
        out.push(q);
      }
      return out.slice(0, -1);
    };
    return [...half(p), ...half(p.reverse())];
  }
  // Where a layout point on a chip's subsystem layer lands in its sprite (0–1).
  function spritePoint(chip, [x, y], group, explode) {
    const { model } = chip.set;
    const rise =
      (chip.set.layers[group] ?? 0) * model.stack.size * SUBSYSTEM_LAYER * clamp01(explode);
    const p = new THREE.Vector3(...model.stack.world(x, y, 0))
      .add(new THREE.Vector3(0, rise + chip.set.silicon.lift(1), 0))
      .project(chip.camera);
    return [(p.x + 1) / 2, (1 - p.y) / 2];
  }

  // ---- Comparison figures -----------------------------------------------------
  const pair = edit.compare?.chips.map((id) => byId.get(id));
  const deltas = pair ? subsystemDeltas(pair[0].set.stats, pair[1].set.stats) : [];
  const highlight = !edit.compare
    ? null
    : edit.compare.highlight === "auto"
      ? improvedSubsystem(deltas)
        ? [improvedSubsystem(deltas).id]
        : null
      : edit.compare.highlight;
  const signed = (n) => (n > 0 ? "+" : n < 0 ? "−" : "±") + Math.abs(n).toLocaleString("en-US");
  // A chip's die: measured, or the simulated size its shot gives (µm).
  const dieOf = (chip) =>
    chip.die ?? (([x0, y0, x1, y1]) => [x1 - x0, y1 - y0])(chip.set.layout.die);
  const spanOf = (chip) => Math.max(...dieOf(chip));
  const largest = Math.max(...chips.map(spanOf));
  const statsLine = (chip) =>
    chip.set.stats.cells.toLocaleString("en-US") +
    " CELLS  ·  " +
    ((dieOf(chip)[0] * dieOf(chip)[1]) / 1e6).toFixed(2) +
    " MM²";
  // Screen position of a sprite point (0–1) for a chip drawn in `rect`: the
  // rect's size is the die's on screen.
  // Keep the pair's left-to-right order through the comparison.
  const isRow = edit.layout === "row";
  const lifting = edit.ring.find((k) => (k.compare ?? 0) > 0)?.t ?? 0;
  const lineupX = (chip) => {
    const index = chips.indexOf(chip);
    return isRow
      ? index
      : Math.sin(((ringValue("spin", lifting) + (360 * index) / chips.length) * Math.PI) / 180);
  };
  const sideOf = !pair ? [] : lineupX(pair[0]) <= lineupX(pair[1]) ? [0, 1] : [1, 0];
  const pairLargest = pair ? Math.max(...pair.map(spanOf)) : largest;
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

  // Give every chip the same micron-to-pixel scale. Reserve room for each
  // package and for whichever card row is wider, then centre the group.
  const rateOf = (chip) => (chip.fps ? chip.fps.toFixed(1) + " FPS" : "");
  function rowSlots(t, card) {
    const scale = ringValue("rowScale", t);
    const available = W * 0.94 * scale;
    const gap = Math.min(40 * u, available / (chips.length * 5));
    const viewWidths = chips.map((chip) => {
      const span = spanOf(chip);
      const margin = chip.set.model.package?.margin ?? 0;
      return (1.13 * (1 + (2 * margin) / chip.set.model.stack.size) * span) / largest;
    });
    const labels = chips.map((chip) => {
      const width = drawTbtTag(ctx, {
        x: 0,
        y: 0,
        text: statsLine(chip),
        alpha: 0,
        u,
        scale: Math.max(0.5, card),
      });
      const rate = rateOf(chip);
      ctx.save();
      ctx.font = TBT_DISPLAY(76 * card * u);
      const nameWidth = ctx.measureText(chip.name.toUpperCase()).width;
      const rateWidth = rate ? ctx.measureText(rate).width + 22 * card * u : 0;
      ctx.restore();
      return Math.max(width, nameWidth + rateWidth) + 12 * u;
    });
    const widthsAt = (size) => viewWidths.map((width, i) => Math.max(width * size, labels[i]));
    const total = (widths) =>
      widths.reduce((sum, width) => sum + width, 0) + gap * (chips.length - 1);
    const budget = Math.max(available, total(labels));
    let low = 0,
      high = H * 0.58;
    for (let i = 0; i < 16; ++i) {
      const middle = (low + high) / 2;
      if (total(widthsAt(middle)) <= budget) low = middle;
      else high = middle;
    }
    const widths = widthsAt(low);
    let cursor = (W - total(widths)) / 2;
    return widths.map((width) => {
      const x = cursor + width / 2;
      cursor += width + gap;
      return { x, scale: low / largest };
    });
  }

  function render(frame) {
    const t = frame / fps;
    const spin = ringValue("spin", t),
      radius = ringValue("radius", t);
    const tilt = ringValue("tilt", t),
      distance = ringValue("distance", t);
    const scale = ringValue("scale", t),
      lift = ringValue("lift", t);
    const blend = clamp01(ringValue("compare", t));
    const compare = isRow ? blend : smoother(blend);
    const cardRing = ringValue("card", t); // card size in the lineup (1 = comparison)
    const slots = isRow ? rowSlots(t, cardRing) : null;
    const rowBottom = H * ringValue("rowY", t);
    const views = chips.map((chip) => viewAt(chip, t));
    const selection = Math.max(...views.map((view) => view.select));
    if (!isRow) {
      ringCamera.position.set(
        0,
        distance * Math.sin((tilt * Math.PI) / 180),
        distance * Math.cos((tilt * Math.PI) / 180),
      );
      ringCamera.lookAt(0, -lift, 0);
      ringCamera.updateMatrixWorld();
    }
    ctx.fillStyle = backdrop;
    ctx.fillRect(0, 0, W, H);

    // Start in the lineup, move the pair into their comparison, and apply
    // any per-chip stage coordinates for the narrated close-ups.
    const placed = chips
      .map((chip, i) => {
        const view = views[i];
        const slot = edit.compare?.chips.indexOf(chip.id) ?? -1;
        const lifted = slot >= 0 ? compare : 0;
        const alpha = (slot >= 0 ? 1 : 1 - compare) * clamp01(view.opacity);
        if (alpha <= 0.002) return null;
        frameChip(chip, view);
        let lineupRect, depth, front;
        if (isRow) {
          const size = slots[i].scale * spanOf(chip) * (1 + 0.07 * view.select);
          const bottom = chip.hull ? Math.max(...chip.hull.map((p) => p[1])) : chip.slab.cy;
          const y =
            rowBottom - ((bottom - chip.slab.cy) * size) / chip.slab.extent - 20 * u * view.select;
          lineupRect = { x: slots[i].x, y, size };
          depth = view.select;
          front = 1 - 0.72 * selection * (1 - view.select);
        } else {
          const angle = ((spin + (360 * i) / chips.length) * Math.PI) / 180;
          const centre = new THREE.Vector3(radius * Math.sin(angle), 0, radius * Math.cos(angle));
          depth = centre.clone().applyMatrix4(ringCamera.matrixWorldInverse).z;
          const p = centre.clone().project(ringCamera),
            q = centre
              .clone()
              .add(new THREE.Vector3(0, 1, 0))
              .project(ringCamera);
          const size = ((Math.abs(q.y - p.y) / 2) * H * scale * spanOf(chip)) / largest;
          lineupRect = {
            x: ((p.x + 1) / 2) * W,
            y: ((1 - p.y) / 2) * H,
            size: size * (1 + 0.08 * view.select),
          };
          front = 0.3 + 0.7 * clamp01((Math.cos(angle) + 1) / 2);
        }
        const compareX = isRow ? 0.265 : 0.29;
        const compareRect = {
          x: W * (sideOf[slot] === 0 ? compareX : 1 - compareX),
          y: H * 0.43,
          size: (H * (isRow ? 0.52 : 0.6) * spanOf(chip)) / pairLargest,
        };
        const staged = isRow ? clamp01(view.stage) : smoother(clamp01(view.stage));
        const stageRect = { x: W * view.stageX, y: H * view.stageY, size: H * view.stageSize };
        const rect = Object.fromEntries(
          ["x", "y", "size"].map((k) => {
            const p = lineupRect[k] + (compareRect[k] - lineupRect[k]) * lifted;
            return [k, p + (stageRect[k] - p) * staged];
          }),
        );
        const light = Math.max(front, view.select, lifted, staged);
        const forward = Math.max(lifted, staged);
        return { chip, view, rect, depth: depth + 100 * forward, alpha, light, lifted: forward };
      })
      .filter(Boolean);
    placed.sort((a, b) => a.depth - b.depth);
    // Back to front: each sprite, then its card (name and measured stats).
    for (const item of placed) {
      const { chip, view, rect, alpha, light, lifted } = item;
      item.render = renderChip(chip, view, rect);
      if (!chip.window) continue;
      ctx.save();
      ctx.globalAlpha = alpha;
      ctx.filter = light < 0.999 ? "brightness(" + light.toFixed(3) + ")" : "none";
      if (chip.hull) {
        ctx.beginPath();
        chip.hull
          .map((h) => toScreen(chip, rect, h))
          .forEach(([hx, hy], i) => ctx[i ? "lineTo" : "moveTo"](hx, hy));
        ctx.closePath();
        ctx.clip();
      }
      ctx.drawImage(chip.canvas, chip.window.x, chip.window.y);
      ctx.restore();
      // Card, centred under the die: the measured stats, then the name and
      // the frame rate in green. Its size follows the shot (ring or
      // comparison), never the die, and each field pixelates on its own.
      if (!chip.hull) continue;
      const hull = chip.hull.map((h) => toScreen(chip, rect, h));
      const centre = (Math.min(...hull.map((h) => h[0])) + Math.max(...hull.map((h) => h[0]))) / 2;
      const bottom = Math.max(...hull.map((h) => h[1]));
      const size = 76 * (cardRing + (1 - cardRing) * lifted);
      // A clear margin under the die, then the tag row, then the name row.
      const ck = size / 76,
        tagScale = Math.max(0.5, ck);
      const cardY = bottom + 22 * u * Math.max(0.6, ck) + TBT_TAG_RISE * tagScale * u;
      const shown = alpha * Math.min(1, light * 1.15) * clamp01(view.card);
      const rateShown = shown * clamp01(view.rate);
      const name = chip.name.toUpperCase(),
        rate = rateOf(chip);
      ctx.save();
      ctx.font = TBT_DISPLAY(size * u);
      const nameWidth = ctx.measureText(name).width,
        rateWidth = rate ? ctx.measureText(rate).width : 0;
      ctx.restore();
      const gap = rate ? 22 * u * ck : 0;
      const start = centre - (nameWidth + clamp01(view.rate) * (gap + rateWidth)) / 2;
      // A note (what the frame rate means) replaces the stats as the rate shows.
      // The stats fade out before the note fades in, so the two never overlap.
      const note = chip.note && rate ? clamp01(view.rate) : 0;
      const statsOut = 1 - clamp01(note * 2),
        noteIn = clamp01(note * 2 - 1);
      if (statsOut > 0)
        drawTbtTag(ctx, {
          x: centre,
          y: cardY,
          side: 0,
          text: statsLine(chip),
          alpha: shown * statsOut,
          u,
          scale: tagScale,
          redact: view.redactStats,
        });
      if (noteIn > 0)
        drawTbtTag(ctx, {
          x: centre,
          y: cardY,
          side: 0,
          text: chip.note,
          alpha: shown * noteIn,
          u,
          scale: tagScale,
        });
      drawTbtWord(ctx, {
        x: start,
        y: cardY,
        side: 1,
        text: name,
        u,
        size,
        alpha: shown,
        redact: view.redactName,
        color: Array.isArray(chip.color) ? new THREE.Color(...chip.color).getStyle() : chip.color,
      });
      if (rate)
        drawTbtWord(ctx, {
          x: start + nameWidth + gap,
          y: cardY,
          side: 1,
          text: rate,
          color: TBT.green,
          u,
          size,
          alpha: rateShown,
          redact: view.redactFps,
        });
    }
    // The improved subsystem on the second chip of a comparison: a redline
    // from its layer to the margin, with its measured change.
    const callout = clamp01(ringValue("callout", t));
    const improved = pair && placed.find((p) => p.chip === pair[1]);
    if (improved?.chip.window && highlight && callout > 0) {
      const item = improved;
      const group = pair[1].set.groups.ids.indexOf(highlight[0]);
      const wanted = new Set(highlight.map((id) => pair[1].set.groups.ids.indexOf(id)));
      const { at } = pair[1].set.patch((k) => wanted.has(k));
      const [sx, sy] = spritePoint(pair[1], at, group, item.view.explode);
      const [px, py] = toScreen(pair[1], item.rect, [sx, sy]);
      // The callout runs to the outer margin on the improved chip's side.
      const out = item.rect.x < W / 2 ? -1 : 1,
        edge = (x) => (out > 0 ? x : W - x);
      const margin = edge(W * 0.95 - 10 * u),
        ey = Math.max(150 * u, py - 150 * u);
      const words = smoother(clamp01((callout - 0.35) / 0.65));
      drawRedline(ctx, {
        from: [px, py],
        to: [edge(W * 0.88), ey],
        side: out,
        draw: smoother(clamp01(callout / 0.6)),
        u,
      });
      const change = highlight.reduce(
        (n, id) => n + (deltas.find((d) => d.id === id)?.cells ?? 0),
        0,
      );
      const label = SUBSYSTEMS.groups.find((g) => g.id === highlight[0]).label;
      drawTbtLabel(ctx, {
        x: margin,
        y: ey,
        side: -out,
        tag: signed(change) + " CELLS",
        name: label.toUpperCase(),
        color: new THREE.Color(...pair[1].set.groups.colors[group]).getStyle(),
        u,
        size: 64,
        alpha: words,
      });
    }
    const fade = clamp01(ringValue("fade", t));
    if (fade < 1) {
      ctx.fillStyle = "rgba(0,0,0," + (1 - fade) + ")";
      ctx.fillRect(0, 0, W, H);
    }
  }

  if (document.fonts?.load)
    await Promise.all(
      ["900 34px Archivo", "600 20px 'JetBrains Mono'"].map((f) =>
        document.fonts.load(f).catch(() => {}),
      ),
    );
  publishClip({ count, fps, canvas: output, render });
  if (params.has("export")) return;
  const { loop, clip } = previewTransport(count, fps, params);
  loop.animate(() => {
    render(clip.frame);
    return true;
  });
})().catch((error) => {
  document.body.dataset.filmError = error.stack || error.message;
  console.error(error);
});
