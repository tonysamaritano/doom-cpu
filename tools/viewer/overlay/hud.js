"use strict";

// The film's on-screen layer, drawn on a 2D canvas over each rendered frame:
// titles, captions, credits, the cycle/fetch/retire readouts, stage labels
// hung from points on the die, and the five-slot pipeline strip. Every value
// shown comes from the bake (readouts, retirements, occupancy) or the shot.
// Tony Builds Things uses Redline for leaders, markers and tags
// and warm ink for names.
const TBT = (() => {
  const hsv = (h, s, v) => {
    const f = (n) => {
      const k = (n + h / 60) % 6;
      return (v / 100) * (1 - (s / 100) * Math.max(0, Math.min(k, 4 - k, 1)));
    };
    return "rgb(" + [f(5), f(3), f(1)].map((c) => Math.round(255 * c)).join(",") + ")";
  };
  // Signal green is not a design-repo token: a measured result (frame rate)
  // at Redline's value and saturation.
  return {
    red: hsv(8, 72, 95),
    redText: hsv(8, 50, 100),
    ink: hsv(39, 8, 94),
    muted: hsv(39, 6, 66),
    green: hsv(140, 62, 88),
  };
})();
const TBT_DISPLAY = (px) => "extra-condensed 900 " + px + "px Archivo, 'Arial Narrow', sans-serif";
const TBT_MONO = (px) => "600 " + px + "px 'JetBrains Mono', Menlo, monospace";

// A redline leader: a dot on the subject and a 2 px square-ended line with one
// knee out to the label. `draw` (0–1) is how much of it has drawn out. Sizes
// are set at 1080p and scaled by `u`.
function drawRedline(ctx, { from: [x, y], to: [mx, my], side, draw = 1, alpha = 1, u = 1 }) {
  if (draw <= 0 || alpha <= 0) return;
  const path = [
    [x, y],
    [x + side * Math.min(60 * u, Math.abs(mx - x) / 3), my],
    [mx, my],
  ];
  const lengths = path.slice(1).map((q, i) => Math.hypot(q[0] - path[i][0], q[1] - path[i][1]));
  let left = draw * (lengths[0] + lengths[1]);
  ctx.save();
  ctx.strokeStyle = ctx.fillStyle = TBT.red;
  ctx.lineWidth = 2 * u;
  ctx.lineCap = "square";
  ctx.globalAlpha = alpha;
  ctx.beginPath();
  ctx.arc(x, y, 4.5 * u, 0, 2 * Math.PI);
  ctx.fill();
  ctx.beginPath();
  ctx.moveTo(x, y);
  for (let i = 0; i < 2 && left > 0; ++i) {
    const f = Math.min(1, left / lengths[i]);
    ctx.lineTo(
      path[i][0] + (path[i + 1][0] - path[i][0]) * f,
      path[i][1] + (path[i + 1][1] - path[i][1]) * f,
    );
    left -= lengths[i];
  }
  ctx.stroke();
  ctx.restore();
}

// Pixelate whatever `paint(ctx)` draws inside `box` [x, y, w, h]: `amount`
// 0 draws it plainly, 1 in blocks of `block` px, so the shape of a label
// shows while its words cannot be read.
const pixelScratch = { canvas: null, small: null };
function drawPixelated(ctx, amount, box, block, paint) {
  const size = Math.round(block * Math.min(1, Math.max(0, amount)));
  if (size < 2) {
    paint(ctx);
    return;
  }
  const { width: W, height: H } = ctx.canvas;
  pixelScratch.canvas ??= document.createElement("canvas");
  pixelScratch.small ??= document.createElement("canvas");
  const full = pixelScratch.canvas,
    small = pixelScratch.small;
  if (full.width !== W || full.height !== H) {
    full.width = W;
    full.height = H;
  }
  const g = full.getContext("2d");
  const [bx, by, bw, bh] = box.map(Math.round);
  g.clearRect(bx, by, bw, bh);
  g.save();
  g.beginPath();
  g.rect(bx, by, bw, bh);
  g.clip();
  paint(g);
  g.restore();
  const sw = Math.max(1, Math.ceil(bw / size)),
    sh = Math.max(1, Math.ceil(bh / size));
  if (small.width < sw || small.height < sh) {
    small.width = Math.max(small.width, sw);
    small.height = Math.max(small.height, sh);
  }
  const s = small.getContext("2d");
  s.clearRect(0, 0, sw, sh);
  s.imageSmoothingEnabled = true;
  s.drawImage(full, bx, by, bw, bh, 0, 0, sw, sh);
  ctx.save();
  ctx.imageSmoothingEnabled = false;
  ctx.drawImage(small, 0, 0, sw, sh, bx, by, sw * size, sh * size);
  ctx.restore();
}

// A TBT label: a square marker and the tag in JetBrains Mono above the name in
// Archivo ExtraCondensed Black. (x, y) is the inner edge of the label at the
// tag's baseline area; `side` 1 reads rightward, -1 leftward. `redact`
// pixelates { tag, name } (0–1 each). Returns the label's box.
function drawTbtLabel(
  ctx,
  { x, y, side = 1, tag, name, color = TBT.ink, alpha = 1, u = 1, size = 76, redact = {} },
) {
  const k = size / 76;
  ctx.save();
  ctx.font = TBT_DISPLAY(size * u);
  const nameWidth = name ? ctx.measureText(name).width : 0;
  ctx.font = TBT_MONO(22 * u * Math.max(0.75, k));
  ctx.letterSpacing = 3 * u + "px";
  const tagWidth = tag ? ctx.measureText(tag).width + 22 * u : 0;
  ctx.restore();
  const width = Math.max(nameWidth, tagWidth) + 8 * u;
  const box = [side > 0 ? x - 4 * u : x - width, y - 40 * u, width + 4 * u, (40 + 70 * k) * u];
  if (alpha <= 0) return box;
  if (tag) drawTbtTag(ctx, { x, y, side, text: tag, alpha, u, size, redact: redact.tag ?? 0 });
  if (name)
    drawTbtWord(ctx, { x, y, side, text: name, color, alpha, u, size, redact: redact.name ?? 0 });
  return box;
}

// A label's tag row: a square Redline marker, then the tag in JetBrains Mono
// (y as for drawTbtLabel). `side` 1 reads rightward from x, -1 leftward to
// it, 0 centres marker and text on x. Pixelated by `redact` on its own.
// Returns the row's width.
function drawTbtTag(ctx, { x, y, side = 1, text, alpha = 1, u = 1, size = 76, scale, redact = 0 }) {
  // The whole row (type, marker, spacing) scales together; by default it
  // stays legible beside small names.
  const k = (scale ?? Math.max(0.75, size / 76)) * u,
    font = TBT_MONO(22 * k);
  ctx.save();
  ctx.font = font;
  ctx.letterSpacing = 3 * k + "px";
  const textWidth = ctx.measureText(text).width,
    width = textWidth + 22 * k;
  ctx.restore();
  if (alpha <= 0) return width;
  // The marker's left edge, and where the text starts (reading rightward).
  const start = side > 0 ? x : side < 0 ? x - width : x - width / 2;
  ctx.save();
  ctx.globalAlpha = alpha;
  ctx.fillStyle = TBT.red;
  ctx.fillRect(side < 0 ? x - 13 * k : start, y - 29 * k, 13 * k, 13 * k);
  ctx.restore();
  const textStart = side < 0 ? x - width - 4 * k : start + 22 * k;
  drawPixelated(
    ctx,
    redact,
    [textStart - 4 * k, y - 40 * k, textWidth + 8 * k, 34 * k],
    9 * Math.max(u, k),
    (g) => {
      g.save();
      g.globalAlpha = alpha;
      g.textAlign = "left";
      g.fontKerning = "normal";
      g.textBaseline = "alphabetic";
      g.shadowColor = "rgba(0,0,0,0.55)";
      g.shadowBlur = 14 * k;
      g.font = font;
      g.letterSpacing = 3 * k + "px";
      g.fillStyle = TBT.redText;
      g.fillText(text, side < 0 ? x - width : textStart, y - 14 * k);
      g.restore();
    },
  );
  return width;
}
// The tag row's height above a label's y, for laying labels out.
const TBT_TAG_RISE = 30;

// One word in the display face on a TBT label's name row (y as for
// drawTbtLabel), pixelated by `redact` (0–1) on its own.
function drawTbtWord(
  ctx,
  { x, y, side = 1, text, color = TBT.ink, alpha = 1, u = 1, size = 76, redact = 0 },
) {
  const k = size / 76;
  ctx.save();
  ctx.font = TBT_DISPLAY(size * u);
  const width = ctx.measureText(text).width;
  ctx.restore();
  const box = [side > 0 ? x - 4 * u : x - width - 8 * u, y - 4 * u, width + 12 * u, 80 * k * u];
  if (alpha <= 0) return box;
  drawPixelated(ctx, redact, box, 9 * u * Math.max(1, k) * 1.6, (g) => {
    g.save();
    g.globalAlpha = alpha;
    g.textAlign = side > 0 ? "left" : "right";
    g.fontKerning = "normal";
    g.textBaseline = "alphabetic";
    g.shadowColor = "rgba(0,0,0,0.55)";
    g.shadowBlur = 14 * u;
    g.font = TBT_DISPLAY(size * u);
    g.fillStyle = color;
    g.fillText(text, x, y + 62 * k * u);
    g.restore();
  });
  return box;
}

function filmHud(ctx, W, H, { edit, activity, layout, stack, camera, lift, stageColor }) {
  const bake = activity.source;
  const { stageOfCell } = activity;
  const { centerX, centerY } = stack;
  const smooth = smoother;
  // ---- Readouts ------------------------------------------------------------
  const readout = (name, tick) => {
    const r = bake.readouts[name];
    let value = r.initial;
    for (const [t, v] of r.events) {
      if (t > tick) break;
      value = v;
    }
    return value;
  };
  function lastRetire(tick) {
    return bake.retirements.findLast((event) => event.at <= tick);
  }
  const hex = (n) => "0x" + (n >>> 0).toString(16).padStart(8, "0");
  const asmAt = (pc, absolute) =>
    (edit.programs ?? []).find((p) => absolute >= p.from && absolute < p.to)?.asm[String(pc)];

  // Each stage's label sits over its densest patch of cells.
  const stagePatch = densestPatches(layout, stageOfCell, 10, [centerX, centerY]);
  const anchors = Array.from({ length: 7 }, (_, s) => stagePatch((k) => k === s).at);
  const css = (c, a = 1) =>
    "rgba(" +
    c.map((v) => Math.round(255 * Math.min(1, Math.pow(v, 0.8)))).join(",") +
    "," +
    a +
    ")";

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
  const sans = (weight, size) =>
    weight + " " + size + "px 'Helvetica Neue', Helvetica, Arial, sans-serif";
  const mono = (weight, size) => weight + " " + size + "px Menlo, 'SF Mono', Consolas, monospace";
  function rounded(x, y, w, h, r) {
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, r);
  }
  // Labels hang from a point on each stage's layer.
  function labels(t, stage) {
    for (const label of edit.labels ?? []) {
      if (label.groups) continue;
      const alpha = Math.min(
        fadeIn(t, label.from, label.from + 0.6),
        1 - fadeIn(t, label.to - 0.6, label.to),
      );
      if (alpha <= 0.001) continue;
      const s = label.stage,
        [ax, ay] = label.at ?? anchors[s];
      const p = new THREE.Vector3(...stack.world(ax, ay, 0)).add(
        new THREE.Vector3(0, stage.lift[s] + lift(label.height ?? 1), 0),
      );
      const v = p.clone().project(camera);
      if (v.z > 1 || Math.abs(v.x) > 1.2 || Math.abs(v.y) > 1.2) continue;
      const x = ((v.x + 1) / 2) * W,
        y = ((1 - v.y) / 2) * H;
      const side = label.side ?? 1,
        reach = 70 * alpha;
      const rise = label.rise ?? 70,
        ex = x + side * (40 + reach),
        ey = y - rise;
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
      const align = side > 0 ? "left" : "right",
        tx = ex + side * 12;
      text(label.text, tx, ey + 10, sans(700, 34), css(color), align, alpha);
      text(label.sub, tx, ey + 44, sans(400, 22), "rgba(236,230,216,0.8)", align, alpha);
    }
  }
  // ---- Redline callouts (Tony Builds Things) ---------------------------------
  // A label with `groups` names a subsystem on the exploded stack: a tomato
  // dot on its densest patch of cells, at that subsystem's height, and a
  // leader out to the margin. The tag line is JetBrains Mono 600 in Redline
  // ink and the name Archivo ExtraCondensed Black in ink. The leader draws
  // outward first; the words follow. Every number shown comes from the layout.
  const subsystems = (edit.labels ?? []).some((l) => l.groups)
    ? (() => {
        const g = subsystemGroups(layout, netlistGraph(layout), SUBSYSTEMS);
        const layers = subsystemLayers(g),
          patch = densestPatches(layout, (cell) => g.cells[cell], 8, [centerX, centerY]);
        const cache = new Map();
        return {
          anchor(ids) {
            const key = ids.join();
            if (!cache.has(key)) {
              const wanted = new Set(ids.map((id) => g.ids.indexOf(id)));
              const { at, of } = patch((k) => wanted.has(k));
              cache.set(key, { at, group: of });
            }
            return cache.get(key);
          },
          // Height of a group's layer above the die, as signal-modes.js lifts it.
          lift: (group, explode) =>
            (layers[group] ?? 0) * stack.size * SUBSYSTEM_LAYER * clamp01(explode),
          cells: (ids) => ids.reduce((n, id) => n + (g.counts[g.ids.indexOf(id)] ?? 0), 0),
          // A subsystem's legend colour, as the viewer's legend shows it.
          color: (id) => new THREE.Color(...g.colors[g.ids.indexOf(id)]).getStyle(),
        };
      })()
    : null;
  // Callouts stay up from their reveal until `to` and follow the camera:
  // every frame projects each dot from its subsystem's exploded layer. A
  // label keeps the side it is given (`side`, or the side of the frame its
  // part is on), and labels on one side stack without overlapping, in the
  // order their parts appear from top to bottom.
  function callouts(t, stage) {
    const u = H / 1080; // sizes are set at 1080p and scale with the frame
    const safe = 0.05 * W,
      gap = 132 * u;
    const display = TBT_DISPLAY(76 * u);
    const placed = [];
    for (const label of edit.labels ?? []) {
      if (!label.groups) continue;
      // The leader draws out and the words follow; short callouts compress
      // the same beats.
      const span = label.to - label.from,
        k = Math.min(1, span / 1.6);
      const out = 1 - fadeIn(t, label.to - 0.45 * k, label.to);
      const draw = smooth(fadeIn(t, label.from, label.from + 0.4 * k)) * out;
      const words = smooth(fadeIn(t, label.from + 0.15 * k, label.from + 0.55 * k)) * out;
      if (draw <= 0.001) continue;
      const {
        at: [ax, ay],
        group,
      } = subsystems.anchor(label.groups);
      const rise = subsystems.lift(group, stage.explode ?? 0);
      const p = new THREE.Vector3(...stack.world(label.at?.[0] ?? ax, label.at?.[1] ?? ay, 0))
        .add(new THREE.Vector3(0, rise + lift(label.height ?? 1), 0))
        .project(camera);
      if (p.z > 1 || Math.abs(p.x) > 1.1 || Math.abs(p.y) > 1.1) continue;
      const x = ((p.x + 1) / 2) * W,
        y = ((1 - p.y) / 2) * H;
      const name = String(label.text).toUpperCase();
      ctx.save();
      // The font shorthand resets stretch, so it carries the width itself.
      ctx.font = display;
      const width = ctx.measureText(name).width + 18 * u;
      ctx.restore();
      const side = label.side ?? (x > W / 2 ? 1 : -1);
      // Leaders go to the margin, never across the part; words stay inside
      // a 5% safe area.
      const margin =
        side > 0
          ? Math.min(W - safe - width, Math.max(x + 80 * u, W - (label.margin ?? 0.26) * W))
          : Math.max(safe + width, Math.min(x - 80 * u, (label.margin ?? 0.26) * W));
      // Text colour: "subsystem" takes the first group's chip colour, a CSS
      // colour or [r, g, b] (0–1) sets it, and the default is TBT ink.
      const color =
        label.color === "subsystem"
          ? subsystems.color(label.groups[0])
          : Array.isArray(label.color)
            ? new THREE.Color(...label.color).getStyle()
            : (label.color ?? TBT.ink);
      placed.push({
        label,
        name,
        x,
        y,
        side,
        margin,
        ey: y + (label.rise ?? -60) * u,
        draw,
        words,
        out,
        color,
      });
    }
    for (const side of [-1, 1]) {
      const column = placed.filter((c) => c.side === side).sort((a, b) => a.ey - b.ey);
      const top = 150 * u,
        bottom = H - 150 * u;
      column.forEach((c, i) => {
        c.ey = Math.max(c.ey, top, i ? column[i - 1].ey + gap : -Infinity);
      });
      for (let i = column.length - 1; i >= 0; --i)
        column[i].ey = Math.min(
          column[i].ey,
          i < column.length - 1 ? column[i + 1].ey - gap : bottom,
        );
    }
    for (const { label, name, x, y, side, margin, ey, draw, words, out, color } of placed) {
      drawRedline(ctx, { from: [x, y], to: [margin, ey], side, draw, alpha: out, u });
      // Tag: the stage abbreviation and a measured count.
      const tag = [
        label.tag,
        label.count === false
          ? null
          : subsystems.cells(label.groups).toLocaleString("en-US") + " CELLS",
      ]
        .filter(Boolean)
        .join("  ·  ");
      drawTbtLabel(ctx, {
        x: margin + side * 18 * u,
        y: ey,
        side,
        tag,
        name,
        color,
        alpha: words,
        u,
      });
    }
  }
  // Five slots read from the pipeline registers. A word slides to the next
  // stage on the clock edge that moves it.
  const STAGE_TITLES = bake.pipelineLabels?.map((label) => label.toUpperCase()) ?? [
    "FETCH",
    "DECODE",
    "EXECUTE",
    "MEMORY",
    "WRITE BACK",
  ];
  function strip(t, tick) {
    const alpha = Math.max(
      0,
      ...[]
        .concat(edit.strip ?? [])
        .map((w) => Math.min(fadeIn(t, w.from, w.from + 0.8), 1 - fadeIn(t, w.to - 0.8, w.to))),
    );
    if (alpha <= 0.01) return;
    const cycles = bake.pipeline;
    let k = cycles.findIndex((c) => c[0] > tick);
    if (k < 0) k = cycles.length - 1;
    const now = cycles[k],
      before = cycles[k - 1] ?? [now[0] - 2, -1, -1, -1, -1, -1];
    const edge = before[0],
      a = smooth(clamp01((tick - edge) / 0.8));
    const slotW = 262,
      slotH = 62,
      gap = 22,
      x0 = (W - 5 * slotW - 4 * gap) / 2,
      y0 = H - 122;
    const slotX = (s) => x0 + s * (slotW + gap);
    ctx.globalAlpha = alpha;
    shade(H - 300, H, 0, 0.75);
    for (let s = 0; s < 5; ++s) {
      const c = stageColor[s],
        busy = now[1 + s] >= 0;
      text(
        STAGE_TITLES[s],
        slotX(s) + 4,
        y0 - 14,
        sans(700, 19),
        css(c, busy ? 1 : 0.55),
        "left",
        alpha,
      );
      ctx.globalAlpha = alpha;
      rounded(slotX(s), y0, slotW, slotH, 10);
      ctx.fillStyle = "rgba(8,10,14,0.55)";
      ctx.fill();
      ctx.strokeStyle = css(c, busy ? 0.85 : 0.3);
      ctx.lineWidth = busy ? 2.5 : 1.5;
      ctx.stroke();
      if (s < 4) {
        const cx = slotX(s) + slotW + gap / 2,
          cy = y0 + slotH / 2;
        ctx.strokeStyle = "rgba(236,230,216,0.35)";
        ctx.lineWidth = 2;
        ctx.beginPath();
        ctx.moveTo(cx - 4, cy - 7);
        ctx.lineTo(cx + 3, cy);
        ctx.lineTo(cx - 4, cy + 7);
        ctx.stroke();
      }
    }
    const absolute = bake.from + now[0];
    function pill(pc, position, colorFrom, colorTo, opacity, scale = 1) {
      if (opacity <= 0.01) return;
      const color = mixRGB(
        stageColor[colorFrom],
        stageColor[colorTo],
        clamp01(position - colorFrom),
      );
      const w = (slotW - 14) * scale,
        h = (slotH - 14) * scale;
      const x = x0 + position * (slotW + gap) + (slotW - w) / 2,
        y = y0 + (slotH - h) / 2;
      ctx.globalAlpha = alpha * opacity;
      rounded(x, y, w, h, 8);
      ctx.fillStyle = css(color, 0.92);
      ctx.fill();
      ctx.globalAlpha = 1;
      const asm = asmAt(pc, absolute);
      text(
        asm ?? hex(pc),
        x + w / 2,
        y + h / 2 + 8,
        mono(600, asm ? 22 : 19),
        asm ? "#0b0d10" : "rgba(11,13,16,0.6)",
        "center",
        alpha * opacity,
      );
    }
    for (let s = 0; s < 5; ++s) {
      const pc = now[1 + s];
      if (pc < 0) continue;
      if (!bake.pipelineLabels && s > 0 && before[s] === pc && before[1 + s] !== pc)
        pill(pc, s - 1 + a, s - 1, s, 1);
      else if (before[1 + s] === pc) pill(pc, s, s, s, 1);
      else pill(pc, s - 0.35 * (1 - a), s, s, a, 0.85 + 0.15 * a);
    }
    for (let s = 0; s < 5; ++s) {
      const pc = before[1 + s];
      if (pc < 0 || now[1 + s] === pc || (!bake.pipelineLabels && s < 4 && now[2 + s] === pc))
        continue;
      // A finished word leaves to the right; a discarded one fades in place.
      if (s === 4) pill(pc, 4 + 0.45 * a, 4, 4, 1 - a);
      else pill(pc, s, s, s, (1 - a) * 0.8, 1 - 0.15 * a);
    }
    // Committed results rise out of write back.
    for (const r of bake.retirements) {
      const age = tick - r.at;
      if (age < 0 || age > 2.4 || !r.write || !r.rd) continue;
      const rise = smooth(clamp01(age / 2.4));
      const value = Math.abs(r.data | 0) < 1e5 ? String(r.data | 0) : hex(r.data);
      text(
        "r" + r.rd + " ← " + value,
        slotX(4) + slotW,
        y0 - 50 - 40 * rise,
        mono(700, 34),
        css(stageColor[4]),
        "right",
        alpha * (1 - rise * rise),
      );
    }
    // The heartbeat: a pulse on every rising edge, and the cycle count.
    const beat = Math.exp(-Math.max(0, tick - edge) * 2.2);
    ctx.globalAlpha = alpha;
    ctx.fillStyle = "rgba(243,196,122," + (0.25 + 0.75 * beat) + ")";
    ctx.beginPath();
    ctx.arc(x0 - 46, y0 + slotH / 2, 7 + 6 * beat, 0, 2 * Math.PI);
    ctx.fill();
    ctx.globalAlpha = 1;
    text(
      "CYCLE " + String(Math.floor(absolute / 2)).padStart(3, "0"),
      x0 - 72,
      y0 + slotH / 2 + 9,
      mono(500, 24),
      "rgba(236,230,216,0.85)",
      "right",
      alpha,
    );
  }
  function hud(t, tick, stage) {
    const ink = "#ece6d8",
      dim = "rgba(236,230,216,0.6)",
      accent = "#f3c47a";
    shade(0, 260, 0.5, 0);
    shade(H - 240, H, 0, 0.65);
    for (const title of edit.titles ?? []) {
      const alpha = Math.min(
        fadeIn(t, title.from, title.from + 1.1),
        1 - fadeIn(t, title.to - 1, title.to),
      );
      text(title.text, 96, 140, sans(600, 58), ink, "left", alpha);
      text(title.sub, 98, 192, sans(400, 26), dim, "left", alpha);
    }
    const readouts = edit.readouts;
    const live = readouts
      ? Math.min(
          fadeIn(t, readouts.from, readouts.from + 0.8),
          1 - fadeIn(t, readouts.to - 0.8, readouts.to),
        )
      : 0;
    if (live > 0.01) {
      const reset = readout("reset", tick);
      text(
        "CYCLE " +
          String(Math.floor((bake.from + tick) / 2)).padStart(4, "0") +
          (reset ? "   RESET" : ""),
        96,
        H - 150,
        mono(500, 26),
        reset ? accent : ink,
        "left",
        live,
      );
      text(
        "FETCH " + hex(readout("imem_req_addr", tick)),
        96,
        H - 112,
        mono(500, 26),
        dim,
        "left",
        live,
      );
      const r = lastRetire(tick);
      if (r) {
        const program = (edit.programs ?? []).find(
          (p) => r.at + bake.from >= p.from && r.at + bake.from < p.to,
        );
        const asm = program?.asm[String(r.pc)] ?? "";
        const fresh = Math.exp((-2 * (tick - r.at)) / Math.max(1, edit.glow.captionTicks)) > 0.2;
        text("RETIRE " + hex(r.pc) + "  " + asm, 96, H - 74, mono(500, 26), ink, "left", live);
        if (r.write && r.rd)
          text(
            "r" + r.rd + " ← " + (r.data | 0),
            W - 96,
            H - 74,
            mono(600, 44),
            fresh ? accent : ink,
            "right",
            live,
          );
      }
      (edit.credits ?? []).forEach((line, i) =>
        text(line, W - 96, 64 + 28 * i, sans(400, 20), dim, "right", live),
      );
    }
    labels(t, stage);
    callouts(t, stage);
    strip(t, tick);
    for (const caption of edit.captions ?? []) {
      const alpha = Math.min(
        fadeIn(t, caption.from, caption.from + 0.5),
        1 - fadeIn(t, caption.to - 0.5, caption.to),
      );
      text(caption.text, W / 2, edit.captionY ?? 196, sans(500, 34), ink, "center", alpha);
    }
  }
  return hud;
}
