"use strict";

// Waveforms drawn on a 2D canvas over the picture, synced to the trace cursor:
// the per-cycle strip (clock, reset, fetch address, retirement, stage
// occupancy, memory requests) and the I/O probe. Every value is read from the
// activity model; nothing is synthesised for display.

// Architectural readouts preserve the complete bus even where synthesis
// folded bits to constants. Otherwise display the routed bits and leave gaps
// unknown. Use exact names first and the shallowest hierarchy second.
function traceSignal(activity, graph, name) {
  const readout = activity.source?.readouts?.[name];
  if (readout)
    return {
      edges: readout.events.map(([tick]) => tick),
      value: (tick) => readout.events[eventIndex(readout, tick)]?.[1] ?? readout.initial ?? "x",
    };
  const lookup = (key) => {
    if (graph.netIndex.has(key)) return graph.netIndex.get(key);
    graph.suffixes ??= new Map();
    if (!graph.suffixes.size)
      for (const [k, index] of graph.netIndex) {
        for (let at = k.indexOf("."); at >= 0; at = k.indexOf(".", at + 1)) {
          const tail = k.slice(at + 1),
            prior = graph.suffixes.get(tail);
          if (!prior || prior[0].length > k.length) graph.suffixes.set(tail, [k, index]);
        }
      }
    return graph.suffixes.get(key)?.[1];
  };
  const at = (index) => activity.byIndex.get(index);
  const single = at(lookup(name));
  if (single) return { edges: single.toggles, value: (t) => netValue(single, t).value };
  const bits = Array.from({ length: 32 }, (_, i) => lookup(name + "[" + i + "]"));
  const width = bits.findLastIndex((index) => index !== undefined) + 1;
  const traced = bits.slice(0, width).map(at);
  if (!traced.some(Boolean)) return null;
  const edges = [...new Set(traced.flatMap((b) => b?.toggles ?? []))].sort((a, b) => a - b);
  return {
    edges,
    value(t) {
      const values = traced.map((n) => (n ? netValue(n, t).value : "x"));
      if (values.some((v) => !/^[01]$/.test(v))) return "x";
      return values.reduce((v, b, i) => v + Number(b) * 2 ** i, 0);
    },
  };
}

// Recently changed: how strongly a transition at `at` still flashes at `tick`.
const flashAt = (at, tick, tau = 1.2) =>
  at === null || at > tick ? 0 : Math.exp(-(tick - at) / tau);

// Rows of waveforms in `rect` ([x, y, w, h]). The time axis spans `span`
// ticks with the cursor at 70%: the past is solid, the recorded future dim.
// row: { label, signal, kind: "bit" | "bus" | "lanes", format, lanes, color }
//   bit    a logic level: teal while high, gold where it switched
//   bus    a value per interval with its text, gold at each change
//   lanes  pipeline occupancy: lanes(tick) gives [edge, slot...] records
const waveformWeight = (row) => (row.kind === "lanes" ? (row.labels?.length ?? 2) : 1);
function drawWaveforms(
  ctx,
  [x, y, w, h],
  rows,
  tick,
  {
    span = 24,
    alpha = 1,
    held = [0.16, 0.78, 0.86],
    hot = [1, 0.74, 0.3],
    laneColors = [],
    title = "",
    minTick = 0,
    maxTick = Infinity,
    font = "Menlo, monospace",
    ink = "#ece6d8",
  } = {},
) {
  if (alpha <= 0.01 || !rows.length) return;
  const css = (c, a = 1) =>
    "rgba(" + c.map((v) => Math.round(255 * Math.min(1, v))).join(",") + "," + a + ")";
  const labelW = Math.min(158, w * 0.32),
    valueW = Math.min(118, w * 0.21);
  const plotX = x + labelW,
    plotW = w - labelW - valueW - 12;
  const t0 = tick - 0.7 * span,
    t1 = tick + 0.3 * span;
  const X = (t) => plotX + ((t - t0) / (t1 - t0)) * plotW;
  // Rows share the height by weight; occupancy lanes take two shares.
  const weights = rows.map(waveformWeight),
    unit = h / weights.reduce((a, b) => a + b, 0);
  const tops = weights.map((_, i) => y + unit * weights.slice(0, i).reduce((a, b) => a + b, 0));
  const rowH = unit;
  ctx.save();
  ctx.globalAlpha = alpha;
  // Panel and the cycle grid: a faint line on every rising clock edge.
  ctx.fillStyle = "rgba(6,8,12,0.72)";
  ctx.beginPath();
  ctx.roundRect(x - 14, y - (title ? 40 : 14), w + 28, h + (title ? 54 : 28), 12);
  ctx.fill();
  if (title) {
    ctx.font = "700 15px " + font;
    ctx.fillStyle = "rgba(236,230,216,0.55)";
    ctx.textAlign = "left";
    ctx.fillText(title, x, y - 16, w);
  }
  const clock = rows.find((r) => r.clock)?.signal;
  if (clock) {
    ctx.strokeStyle = "rgba(236,230,216,0.07)";
    ctx.lineWidth = 1;
    for (const e of clock.edges) {
      if (e > t1) break;
      if (e < t0 || Number(clock.value(e)) !== 1) continue;
      ctx.beginPath();
      ctx.moveTo(X(e), y);
      ctx.lineTo(X(e), y + h);
      ctx.stroke();
    }
  }
  ctx.save();
  ctx.beginPath();
  ctx.rect(plotX, y - 4, plotW, h + 8);
  ctx.clip();
  rows.forEach((row, r) => {
    const top = tops[r] + rowH * 0.18,
      bottom = tops[r] + weights[r] * rowH - rowH * 0.18,
      mid = (top + bottom) / 2;
    const color = row.color ?? held;
    if (row.kind === "lanes") {
      // One thin lane per stage; a bar per cycle the stage holds an
      // instruction, brightest on the edge that brought it in.
      const records = row.lanes;
      const lanes = records.length ? records[0].length - 1 : 0;
      const laneTop = tops[r] + 2,
        laneH = (weights[r] * rowH - 4) / Math.max(1, lanes);
      for (let k = 0; k < records.length; ++k) {
        const [edge, ...slots] = records[k];
        const start = k
          ? records[k - 1][0]
          : Math.max(minTick, edge - (records[1]?.[0] - edge || 2));
        if (edge < t0 || start > t1) continue;
        slots.forEach((pc, s) => {
          if (pc < 0) return;
          const fresh = k === 0 || records[k - 1][1 + s] !== pc;
          const c = (row.laneColors ?? laneColors)[s] ?? color;
          ctx.fillStyle = css(c, fresh ? 0.95 : 0.55);
          ctx.fillRect(
            X(start) + 1,
            laneTop + s * laneH + 0.5,
            Math.max(1, X(edge) - X(start) - 2),
            laneH - 1,
          );
        });
      }
      return;
    }
    const s = row.signal;
    if (!s) return;
    const edges = s.edges;
    let lo = 0,
      hi = edges.length;
    while (lo < hi) {
      const m = (lo + hi) >> 1;
      if (edges[m] < t0) lo = m + 1;
      else hi = m;
    }
    const start = Math.max(t0, minTick),
      end = Math.min(t1, maxTick);
    if (start >= end) return;
    let hiEdge = lo;
    while (hiEdge < edges.length && edges[hiEdge] <= end) ++hiEdge;
    const points = [start, ...edges.slice(lo, hiEdge).filter((e) => e > start), end];
    if (row.kind === "bus") {
      for (let i = 0; i + 1 < points.length; ++i) {
        const a = points[i],
          b = points[i + 1];
        if (b <= a) continue;
        const v = s.value(a),
          xa = X(a),
          xb = X(b),
          bevel = Math.min(5, (xb - xa) / 2);
        const flash = i > 0 ? flashAt(a, tick) : 0;
        ctx.beginPath();
        ctx.moveTo(xa, mid);
        ctx.lineTo(xa + bevel, top);
        ctx.lineTo(xb - bevel, top);
        ctx.lineTo(xb, mid);
        ctx.lineTo(xb - bevel, bottom);
        ctx.lineTo(xa + bevel, bottom);
        ctx.closePath();
        ctx.fillStyle = css(color, 0.13 + 0.25 * flash);
        ctx.fill();
        ctx.strokeStyle =
          flash > 0.05
            ? css(hot.map((c, k) => c * flash + color[k] * (1 - flash)))
            : css(color, 0.8);
        ctx.lineWidth = 1.5;
        ctx.stroke();
        const label = (row.format ?? String)(v);
        ctx.font = "500 " + Math.round(Math.min(18, rowH * 0.42)) + "px " + font;
        if (xb - xa > ctx.measureText(label).width + 14) {
          ctx.fillStyle = a > tick ? "rgba(236,230,216,0.45)" : ink;
          ctx.textAlign = "left";
          ctx.fillText(label, Math.max(xa, plotX) + 8, mid + 6);
        }
      }
    } else {
      ctx.lineWidth = 2;
      for (let i = 0; i + 1 < points.length; ++i) {
        const a = points[i],
          b = points[i + 1],
          v = s.value(a);
        const high = Number(v) === 1,
          known = /^[01]$/.test(v);
        const yv = known ? (high ? top : bottom) : mid,
          flash = i > 0 ? flashAt(a, tick) : 0;
        if (high) {
          ctx.fillStyle = css(color, 0.16);
          ctx.fillRect(X(a), top, X(b) - X(a), bottom - top);
        }
        ctx.strokeStyle = known ? css(color, high ? 1 : 0.55) : "rgba(198,142,230,0.65)";
        ctx.beginPath();
        ctx.moveTo(X(a), yv);
        ctx.lineTo(X(b), yv);
        ctx.stroke();
        if (i > 0) {
          ctx.strokeStyle = css(hot, 0.35 + 0.65 * flash);
          ctx.lineWidth = 2 + 2 * flash;
          ctx.beginPath();
          ctx.moveTo(X(a), top);
          ctx.lineTo(X(a), bottom);
          ctx.stroke();
          ctx.lineWidth = 2;
        }
      }
    }
  });
  // The future is recorded but not yet shown on the die: veil it.
  ctx.fillStyle = "rgba(6,8,12,0.55)";
  ctx.fillRect(X(tick), y - 4, plotX + plotW - X(tick), h + 8);
  ctx.restore();
  ctx.strokeStyle = css(hot, 0.9);
  ctx.lineWidth = 2;
  ctx.beginPath();
  ctx.moveTo(X(tick), y - 6);
  ctx.lineTo(X(tick), y + h + 6);
  ctx.stroke();
  rows.forEach((row, r) => {
    const mid = tops[r] + (weights[r] * rowH) / 2;
    ctx.font = "600 " + Math.round(Math.max(8, Math.min(17, rowH * 0.54))) + "px " + font;
    ctx.textAlign = "right";
    if (row.kind === "lanes" && row.labels) {
      const record = row.lanes[eventIndex({ events: row.lanes }, tick) + 1];
      const laneH = (weights[r] * rowH - 4) / row.labels.length;
      row.labels.forEach((label, index) => {
        const textY = tops[r] + 2 + (index + 0.66) * laneH;
        ctx.textAlign = "right";
        ctx.fillStyle = css(row.laneColors[index], 0.95);
        ctx.fillText(label, plotX - 10, textY, labelW - 7);
        if (record?.[index + 1] >= 0) {
          ctx.textAlign = "left";
          ctx.fillText(
            "0x" + record[index + 1].toString(16).padStart(8, "0"),
            plotX + plotW + 11,
            textY,
            valueW,
          );
        }
      });
      return;
    }
    ctx.fillStyle =
      row.signal || row.kind === "lanes" ? "rgba(236,230,216,0.78)" : "rgba(236,230,216,0.3)";
    ctx.fillText(row.label, plotX - 10, mid + 4, labelW - 7);
    const value = row.signal?.value(tick);
    if (value !== undefined) {
      const label = row.kind === "bus" ? (row.format ?? String)(value) : String(value);
      ctx.textAlign = "left";
      ctx.fillStyle = "rgba(236,230,216,0.9)";
      ctx.fillText(label, plotX + plotW + 11, mid + 4, valueW);
    }
  });
  ctx.restore();
}

// ---- Row sets ------------------------------------------------------------------
// The per-cycle strip: the clock and reset, the instruction-memory request and
// response, the stage occupancy lanes, retirement and the data-memory port.
// Only rows with recorded signals or occupancy are included.
function cycleRows(activity, graph, { stageColors = [], asmAt } = {}) {
  const hex = (n) => (typeof n === "number" ? "0x" + n.toString(16).padStart(8, "0") : "untraced");
  const signal = (name) => traceSignal(activity, graph, name);
  const rows = [
    { label: "clk", signal: signal("clk"), kind: "bit", clock: true, color: [0.42, 0.5, 1.0] },
    { label: "reset", signal: signal("reset"), kind: "bit", color: [1.0, 0.5, 0.35] },
    { label: "Fetch request", signal: signal("imem_req_valid"), kind: "bit" },
    { label: "Fetch accepted", signal: signal("fetch_accepted"), kind: "bit" },
    { label: "Fetch address", signal: signal("imem_req_addr"), kind: "bus", format: hex },
    { label: "ROM byte offset", signal: signal("rom_byte_offset"), kind: "bus", format: hex },
    { label: "Fetch response", signal: signal("imem_rsp_valid"), kind: "bit" },
    activity.source?.pipeline && {
      label: "F D E M W",
      labels: activity.source.pipelineLabels,
      kind: "lanes",
      lanes: activity.source.pipeline,
    },
    { label: "Retire", signal: signal("retire_valid"), kind: "bit", color: [1.0, 0.36, 0.3] },
    { label: "Commit valid", signal: signal("commit_valid"), kind: "bit", color: [1.0, 0.36, 0.3] },
    {
      label: "Commit PC",
      signal: signal("commit_pc"),
      kind: "bus",
      format: hex,
      color: [1.0, 0.36, 0.3],
    },
    {
      label: "Retired PC",
      signal: signal("retire_pc"),
      kind: "bus",
      format: (pc) => (typeof pc === "number" ? asmAt?.(pc) : null) ?? hex(pc),
      color: [1.0, 0.36, 0.3],
    },
    {
      label: "Data request",
      signal: signal("dmem_req_valid"),
      kind: "bit",
      color: [0.88, 0.4, 1.0],
    },
    { label: "SRAM request", signal: signal("sram_request"), kind: "bit", color: [0.88, 0.4, 1.0] },
    { label: "SRAM write", signal: signal("sram_write"), kind: "bit", color: [0.88, 0.4, 1.0] },
    {
      label: "Data address",
      signal: signal("dmem_req_addr"),
      kind: "bus",
      format: hex,
      color: [0.88, 0.4, 1.0],
    },
    {
      label: "Data response",
      signal: signal("dmem_rsp_valid"),
      kind: "bit",
      color: [0.88, 0.4, 1.0],
    },
  ].filter((r) => r && (r.signal || r.kind === "lanes"));
  for (const row of rows) if (row.kind === "lanes") row.laneColors = stageColors;
  return rows;
}

// The probe of an I/O selection: each of its nets, and the whole bus when a
// net is one bit of one, over the clock for reference.
function probeRows(activity, graph, layout, selection) {
  const rows = [],
    seen = new Set();
  const clock = traceSignal(activity, graph, "clk");
  if (clock)
    rows.push({ label: "clk", signal: clock, kind: "bit", clock: true, color: [0.42, 0.5, 1.0] });
  for (const [net, level] of selection.nets) {
    if (level !== 0) continue;
    const name = unescapeNet(layout.nets[net][0]);
    const s = activity.byIndex.get(net);
    const recorded = traceSignal(activity, graph, name);
    rows.push({
      label: name.length > 22 ? "…" + name.slice(-21) : name,
      kind: "bit",
      color: [1, 0.9, 0.7],
      signal: s
        ? { name, width: 1, bits: [s], edges: s.toggles, value: (t) => netValue(s, t).value }
        : recorded,
    });
    const bus = name.match(/^(.*)\[\d+\]$/)?.[1];
    if (bus && !seen.has(bus)) {
      seen.add(bus);
      const whole = traceSignal(activity, graph, bus);
      if (whole)
        rows.push({
          label: bus.length > 22 ? "…" + bus.slice(-21) : bus,
          kind: "bus",
          signal: whole,
          format: (n) => (typeof n === "number" ? "0x" + n.toString(16) : "untraced"),
        });
    }
    if (rows.length > 6) break;
  }
  return rows;
}

// Die view uses the same time axis and digital renderer as the cycle scope.
function drawDieScope(ctx, activity, tick, alpha = 1) {
  const readouts = activity?.source?.readouts;
  if (!readouts?.clk || alpha <= 0) return;
  const column = readouts.pixel_write?.events.length;
  const names = column
    ? [
        ["Clock", "clk"],
        ["Texel", "texel_active"],
        ["Pixel WE", "pixel_write"],
      ]
    : [
        ["Clock", "clk"],
        ["SRAM WE", "sram_write"],
        ["UART TX", "tx"],
      ];
  const rows = names
    .filter(([, key]) => readouts[key])
    .map(([label, key]) => ({ label, kind: "bit", signal: traceSignal(activity, null, key) }));
  const cycle = Math.floor((activity.from + tick) / 2) + 1;
  let title = "CYCLE " + cycle;
  if (column) {
    const we = rows.at(-1).signal;
    const edges = rows[0].signal.edges.filter(
      (t) => t > 0 && rows[0].signal.value(t) && we.value(t - 1),
    );
    title += "    /    PIXELS  " + edges.filter((t) => t <= tick).length + " OF " + edges.length;
  }
  const scale = Math.min(ctx.canvas.width / 1280, ctx.canvas.height / 720);
  ctx.save();
  ctx.scale(scale, scale);
  drawWaveforms(ctx, [45, ctx.canvas.height / scale - 125, 510, 86], rows, tick, {
    title,
    alpha,
    maxTick: activity.to - activity.from,
    span: 24,
    font: "monospace",
  });
  ctx.restore();
}
