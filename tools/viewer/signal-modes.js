"use strict";

const SWITCHING_GOLD = [1.6, 0.78, 0.19];
const HELD_TEAL = [0.05, 0.65, 0.6];

function clockEdges(signal) {
  return signal?.edges.filter((tick) => Number(signal.value(tick)) === 1) ?? [];
}

// A request transfers only if both ends asserted the handshake before the
// sampled edge. A response with no ready signal uses its recorded valid bit.
function transferEdges(activity, graph, name, rising, ready) {
  const validSignal = traceSignal(activity, graph, name);
  const readySignal = ready && traceSignal(activity, graph, ready);
  if (!validSignal || (ready && !readySignal)) return [];
  return rising.filter(
    (edge) =>
      Number(validSignal.value(edge - 1)) === 1 &&
      (!ready || Number(readySignal.value(edge - 1)) === 1),
  );
}

function signalViews(model, tables) {
  const { layout, owners, stack } = model;
  const graph = netlistGraph(layout);
  const groups = subsystemGroups(layout, graph, SUBSYSTEMS);
  const io = ioList(layout, graph);
  const cts = clockTreeDepth(layout, graph);
  const layers = subsystemLayers(groups);
  const ioCache = new Map(),
    routes = new Map();
  const traceCache = new WeakMap();
  let pulseObject, pulseScene, supplies;
  const select = (anchor, depth = 1) => {
    const key = anchor + "|" + depth;
    if (!ioCache.has(key)) ioCache.set(key, ioSelection(layout, graph, anchor ?? "", depth));
    return ioCache.get(key);
  };
  const trace = (activity) => {
    if (!activity) return null;
    if (!traceCache.has(activity)) {
      const rows = cycleRows(activity, graph, {
        stageColors: ["fetch", "decode", "execute", "lsu", "writeback"].map(
          (id) => groups.colors[groups.ids.indexOf(id)],
        ),
      });
      const edges = clockEdges(rows.find((row) => row.clock)?.signal);
      const period =
        edges.length > 1 ? Math.max(1, (edges.at(-1) - edges[0]) / (edges.length - 1)) : 2;
      const chip = layout.name === "risc_doom_chip";
      const sramNets = new Set();
      if (chip)
        for (const [cell, inputs] of graph.inputs) {
          if (!/^fakeram/i.test(layout.cells[cell][1])) continue;
          for (const [index, pin] of inputs)
            if (/^(ce_in|we_in|addr_in|wd_in)/.test(pin)) sramNets.add(index);
        }
      const buses = [
        [
          chip ? "fetch_accepted" : "imem_req_valid",
          chip ? null : "imem_req_ready",
          /^(imem_req_(addr|valid)|core_rom_address)(\[|$)/,
        ],
        ["imem_rsp_valid", null, /^(imem_rsp_(data|valid)|core_rom_data)(\[|$)/],
        [
          chip ? "sram_request" : "dmem_req_valid",
          chip ? null : "dmem_req_ready",
          chip ? sramNets : /^dmem_req_(addr|data|wdata|valid)(\[|$)/,
        ],
        ["dmem_rsp_valid", null, /^dmem_rsp_(data|rdata|valid)(\[|$)/],
      ].map(([valid, ready, pattern]) => ({
        ticks: transferEdges(activity, graph, valid, edges, ready).map((t) => [t]),
        nets: [...graph.netIndex]
          .filter(
            ([name, index]) =>
              (pattern instanceof Set
                ? pattern.has(index)
                : pattern.test(name.split(".").at(-1))) && activity.byIndex.has(index),
          )
          .map(([, index]) => index),
      }));
      const reset = rows.find((row) => row.label === "reset")?.signal;
      const resetRelease = reset?.edges.find(
        (t) => Number(reset.value(t - 1)) === 1 && Number(reset.value(t)) === 0,
      );
      traceCache.set(activity, {
        rows,
        period,
        buses,
        resetRelease,
        firstFetch:
          resetRelease === undefined
            ? undefined
            : buses[0].ticks.find(([edge]) => edge >= resetRelease)?.[0],
      });
    }
    return traceCache.get(activity);
  };
  function ioState(anchor) {
    return typeof anchor === "object" && anchor ? anchor : select(anchor);
  }
  function glow(table, index, color, strength = 1, held = 0) {
    if (index === undefined) return;
    table.image.data.set(
      [color[0] * strength, color[1] * strength, color[2] * strength, held],
      4 * index,
    );
  }
  function tracePaint(activity, tick, flashWidth = 0.19) {
    const info = trace(activity);
    if (!info) return;
    const pipeline = activity.source?.pipeline;
    if (pipeline) {
      const row = pipeline[eventIndex({ events: pipeline }, tick) + 1];
      const stages = activity.source.stages.cells;
      if (row)
        for (let cell = 0; cell < layout.cells.length; ++cell) {
          const stage = stages[cell];
          if (stage < 5 && row[stage + 1] >= 0)
            glow(
              tables.cellGlow,
              cell,
              info.rows.find((r) => r.kind === "lanes").laneColors[stage],
              0.16 +
                0.42 * Math.exp(-Math.max(0, tick - row[0] + info.period) / (0.3 * info.period)),
            );
        }
    }
    // Retain a held level, with a separate warm emission for a transition.
    for (const net of activity.nets) {
      const { value, changed } = netValue(net, tick);
      const flash = flashAt(changed, tick, info.period * flashWidth);
      const color = SWITCHING_GOLD.map(
        (c, i) => c * flash + HELD_TEAL[i] * (Number(value) === 1 ? 0.16 : 0),
      );
      glow(tables.netGlow, net.owner, color, 1, Number(value) === 1 ? 0.36 : 0);
      if (net.driver >= 0 && flash > 0.12) {
        const data = tables.cellGlow.image.data,
          owner = net.driver * 4;
        for (let i = 0; i < 3; ++i)
          data[owner + i] = Math.max(data[owner + i], SWITCHING_GOLD[i] * flash);
      }
    }
  }

  // The viewer's subsystem colours. A film callout may emphasise some groups:
  // they brighten and the rest step back, each keeping its own colour.
  function subsystemLook(group, emphasis) {
    let strength = group === groups.other ? 0.12 : 1.05,
      shown = 1;
    const amount = clamp01(emphasis?.amount ?? 0);
    if (amount > 0) {
      if (emphasis.groups.includes(groups.ids[group])) strength *= 1 + 0.6 * amount;
      else {
        strength *= 1 - 0.75 * amount;
        shown = 1 - 0.55 * amount;
      }
    }
    return { color: groups.colors[group], strength, shown };
  }

  function paint(
    mode,
    { explode = 0, io: anchor, progress = 0, activity, tick = 0, live = 0, emphasis = null } = {},
  ) {
    for (const table of [tables.netGlow, tables.cellGlow, tables.netAux, tables.cellAux]) {
      table.image.data.fill(0);
      table.needsUpdate = true;
    }
    for (const table of [tables.netAux, tables.cellAux]) {
      const d = table.image.data;
      for (let i = 0; i < d.length; i += 4) {
        d[i] = 1;
        d[i + 2] = OTHER_STAGE;
      }
    }
    if (mode === "subsystems") {
      const looks = groups.ids.map((_, g) => subsystemLook(g, emphasis));
      function arrange(index, group, aux, light) {
        aux.image.data[4 * index + 1] =
          layers[group] * stack.size * SUBSYSTEM_LAYER * clamp01(explode);
        aux.image.data[4 * index] = looks[group].shown;
        glow(light, index, looks[group].color, looks[group].strength);
      }
      owners.ownedNets.forEach((n, i) => arrange(i, groups.nets[n], tables.netAux, tables.netGlow));
      groups.cells.forEach((g, i) => arrange(i, g, tables.cellAux, tables.cellGlow));
      // Live: the recorded switching over the subsystem colours, so the
      // exploded stack runs the trace.
      const mix = clamp01(live);
      if (mix > 0 && activity) {
        const base = [tables.netGlow, tables.cellGlow].map((table) => table.image.data.slice());
        // Flashes last most of a clock so the film reads at two clocks a second.
        tracePaint(activity, tick, 0.6);
        // The steady colours step back so a flash reads against them. The
        // clock tree and pad ring switch every edge over large areas, so their
        // flashes stay low and the logic's switching carries the frame.
        const gain = (g) =>
          g === groups.ids.indexOf("clock") || g === groups.ids.indexOf("io") ? 0.35 : 1.7;
        const gains = [
          owners.ownedNets.map((n) => gain(groups.nets[n])),
          Array.from(groups.cells, gain),
        ];
        [tables.netGlow, tables.cellGlow].forEach((table, k) => {
          const d = table.image.data,
            b = base[k];
          for (let i = 0; i < d.length; i += 4) {
            const g = gains[k][i / 4] ?? 1;
            // A white-hot core on the viewer's gold, so a flash separates
            // from yellow and orange stages too.
            const hot = 0.5 * Math.max(d[i], d[i + 1], d[i + 2]);
            for (let c = 0; c < 3; ++c)
              d[i + c] = b[i + c] * (1 - 0.8 * mix) + (d[i + c] + hot) * g * mix;
            d[i + 3] = b[i + 3] + (d[i + 3] - b[i + 3]) * mix;
          }
        });
      }
    } else if (mode === "io") {
      const selection = ioState(anchor);
      for (const [aux, n] of [
        [tables.netAux, owners.ownedNets.length],
        [tables.cellAux, layout.cells.length],
      ])
        for (let i = 0; i < n; ++i) aux.image.data[4 * i] = 0.22;
      const emphasize = (map, aux, light, lookup) => {
        for (const [i, level] of map) {
          const owner = lookup(i);
          if (owner === undefined) continue;
          const color = level === 0 ? SWITCHING_GOLD : level < 0 ? [0.9, 0.35, 0.6] : HELD_TEAL;
          aux.image.data[4 * owner] = 1;
          glow(light, owner, color, level === 0 ? 1.9 : 0.7);
        }
      };
      emphasize(selection.nets, tables.netAux, tables.netGlow, (n) => owners.netOwner.get(n));
      emphasize(selection.cells, tables.cellAux, tables.cellGlow, (c) => c);
    } else if (mode === "cycle") tracePaint(activity, tick);
    else if (mode === "power-up") {
      const visual = "Stylized sequence";
      const info = trace(activity);
      if (progress < 0.42)
        return powerRoutes().length
          ? visual + " · VDD ramp along routed supply metal"
          : visual + " · No routed VDD feed in this layout";
      if (progress < 0.56) {
        const reset = select("pin:reset", 2);
        for (const [index] of reset.nets)
          glow(tables.netGlow, owners.netOwner.get(index), SWITCHING_GOLD, 2);
        return (
          visual +
          (info?.resetRelease !== undefined
            ? " · Recorded reset release at tick " + (activity.from + info.resetRelease)
            : " · Reset release illustration · no recorded edge")
        );
      }
      const depth = Math.floor(clamp01((progress - 0.56) / 0.27) * (cts.depth + 1));
      for (const [index, level] of cts.nets)
        if (level <= depth)
          glow(
            tables.netGlow,
            owners.netOwner.get(index),
            [0.3, 0.55, 1.5],
            level === depth ? 2 : 0.8,
          );
      for (const [index, level] of cts.cells)
        if (level <= depth)
          glow(tables.cellGlow, index, [0.3, 0.55, 1.5], level === depth ? 2 : 0.8);
      if (progress < 0.84)
        return (
          visual +
          (cts.root < 0
            ? " · Clock tree unavailable"
            : " · CTS depth " + Math.min(depth, cts.depth) + " / " + cts.depth)
        );
      if (info?.firstFetch === undefined)
        return visual + " · First fetch unavailable in this capture";
      tracePaint(activity, info.firstFetch);
      return "First recorded fetch after reset · trace tick " + (activity.from + info.firstFetch);
    }
  }

  function path(index) {
    if (!routes.has(index)) {
      const source = netSource(layout, graph, index);
      routes.set(index, source ? routeDistances(layout, index, [source]) : []);
    }
    return routes.get(index);
  }
  function powerRoutes() {
    if (supplies) return supplies;
    supplies = layout.nets.flatMap(([name, special], index) => {
      if (!special || !/^(VDD|VDDIO|VCC)$/i.test(name)) return [];
      const ends = layout.terminals.get(name) ?? [];
      const sources = ends
        .filter(([id, , , role]) => role === "source" || /^pad_vdd(?:io)?_[nesw]\//i.test(id))
        .map(([, x, y, , layer]) => [x, y, layer]);
      return routeDistances(layout, index, sources);
    });
    return supplies;
  }
  function clearPulses() {
    if (!pulseObject) return;
    pulseScene.remove(pulseObject);
    pulseObject.geometry.dispose();
    pulseObject.material.dispose();
    pulseObject = null;
  }
  function pulses(
    scene,
    mode,
    { activity, tick = 0, scale = 1, progress = 0, io: anchor, ceiling = Infinity } = {},
  ) {
    const vertices = [],
      colors = [];
    function line(a, b, color) {
      vertices.push(...a, ...b);
      colors.push(...color, ...color);
    }
    function routed(run, t0, t1, color) {
      for (const segment of run) {
        if (segment[0] > ceiling) continue;
        const clipped = clipRouteSegment(segment, t0, t1);
        if (!clipped) continue;
        const [layer, ax, ay, bx, by] = clipped;
        const slab = stack.slab(layer, scale, 1 + (scale - 1) * 0.05);
        const h = slab.centre + slab.thickness / 2 + 0.05;
        line(stack.world(ax, ay, h), stack.world(bx, by, h), color);
      }
    }
    function pulse(index, u, color) {
      const run = path(index);
      const length = run.reduce((max, r) => Math.max(max, r[5], r[6]), 0);
      routed(run, (u - 0.23) * length, u * length, color);
    }
    if (mode === "cycle") {
      const info = trace(activity);
      if (info)
        for (const bus of info.buses) {
          const i = eventIndex({ events: bus.ticks }, tick);
          if (i < 0) continue;
          const [edge] = bus.ticks[i];
          const u = (tick - edge + 0.15) / info.period;
          if (u > 1.22) continue;
          for (const index of bus.nets) {
            const { value, changed } = netValue(activity.byIndex.get(index), edge - 1);
            if (changed === null && Number(value) !== 1 && !/addr/.test(layout.nets[index][0]))
              continue;
            const color =
              changed !== null && edge - 1 - changed < info.period ? SWITCHING_GOLD : HELD_TEAL;
            pulse(index, u, color);
          }
        }
    } else if (mode === "power-up") {
      if (progress < 0.56) {
        const run = powerRoutes(),
          length = run.reduce((m, r) => Math.max(m, r[5], r[6]), 0);
        const front = clamp01(progress / 0.42) * length;
        routed(run, 0, front, [0.03, 0.36, 0.29]);
        routed(run, front - length * 0.08, front, [0.22, 0.95, 0.69]);
      } else if (progress >= 0.84 && trace(activity)?.firstFetch !== undefined) {
        const info = trace(activity);
        for (const index of info.buses[0].nets)
          pulse(index, (progress - 0.84) / 0.16, SWITCHING_GOLD);
      }
    } else if (mode === "io") {
      const { nets, cells } = ioState(anchor);
      const outlines = new Set();
      for (const [net, level] of nets)
        if (level === 0) {
          const [name, special, segments] = layout.nets[net];
          if (special && supplyName(name)) {
            routed(
              segments.map(([layer, ax, ay, bx, by]) => [layer, ax, ay, bx, by, 0, 0]),
              0,
              Infinity,
              SWITCHING_GOLD,
            );
            continue;
          }
          routed(path(net), 0, Infinity, SWITCHING_GOLD);
          for (const [terminal] of layout.terminals.get(unescapeNet(layout.nets[net][0])) ?? []) {
            const cell = graph.cellIndex.get(terminal.slice(0, terminal.lastIndexOf("/")));
            if (
              cell !== undefined &&
              /^(PAD|COVER)/.test(layout.macroClass.get(layout.cells[cell][1]) ?? "")
            )
              outlines.add(cell);
          }
        }
      for (const [cell, level] of cells) if (level === 0) outlines.add(cell);
      for (const cell of outlines) {
        const [, master, x, y, w, h] = layout.cells[cell];
        const top = stack.layers.findLast((l) => l && l.id <= ceiling);
        if (!top) continue;
        const height =
          layout.macroClass.get(master) === "COVER"
            ? stack.liftY(top.height + top.thickness, scale)
            : 0.3;
        const corners = [
          [x, y],
          [x + w, y],
          [x + w, y + h],
          [x, y + h],
        ].map(([u, v]) => stack.world(u, v, height));
        corners.forEach((a, i) => line(a, corners[(i + 1) % 4], SWITCHING_GOLD));
      }
    }
    clearPulses();
    if (!vertices.length) return;
    const geometry = new THREE.BufferGeometry();
    geometry.setAttribute("position", new THREE.Float32BufferAttribute(vertices, 3));
    geometry.setAttribute("color", new THREE.Float32BufferAttribute(colors, 3));
    pulseObject = new THREE.LineSegments(
      geometry,
      new THREE.LineBasicMaterial({
        vertexColors: true,
        transparent: true,
        opacity: 0.86,
        depthWrite: false,
        toneMapped: false,
      }),
    );
    pulseObject.renderOrder = 12;
    scene.add(pulseObject);
    pulseScene = scene;
  }

  function overlay(canvas, mode, activity, tick, { io: anchor, width, height, dpi } = {}) {
    if (!canvas) return;
    canvas.hidden = mode !== "cycle" && mode !== "io";
    if (canvas.hidden) return;
    if (width === undefined || height === undefined) {
      const rect = canvas.getBoundingClientRect();
      width ??= rect.width;
      height ??= rect.height;
    }
    if (!width || !height) return;
    dpi ??= Math.min(devicePixelRatio, 2);
    if (canvas.width !== Math.round(width * dpi)) canvas.width = Math.round(width * dpi);
    if (canvas.height !== Math.round(height * dpi)) canvas.height = Math.round(height * dpi);
    const ctx = canvas.getContext("2d");
    ctx.setTransform(dpi, 0, 0, dpi, 0, 0);
    ctx.clearRect(0, 0, width, height);
    const info = trace(activity);
    const rows =
      info && (mode === "cycle" ? info.rows : probeRows(activity, graph, layout, ioState(anchor)));
    const hasSignal = rows?.some((r) => r.signal || r.kind === "lanes");
    const x = 28,
      w = Math.max(0, width - x * 2);
    if (w < 120) return;
    if (!hasSignal) {
      ctx.font = "13px Menlo, monospace";
      ctx.fillStyle = "#eae7e0";
      const supply = mode === "io" && selectedSupply(layout, graph, ioState(anchor).anchor);
      ctx.fillText(
        supply
          ? supply + " · supply untraced"
          : activity
            ? "No waveform recorded for this selection"
            : "Load a trace to show waveforms",
        x,
        height - 22,
        w,
      );
      return;
    }
    const rowWeight = rows.reduce((n, row) => n + waveformWeight(row), 0);
    const h = Math.min(height * 0.42, Math.max(34, rowWeight * 23));
    const title =
      mode === "cycle"
        ? "Recorded trace · gold transitions · teal held levels · route motion stylized"
        : "I/O probe · " +
          (ioState(anchor).anchor || "select an input or output") +
          (selectedSupply(layout, graph, ioState(anchor).anchor) ? " · supply untraced" : "");
    drawWaveforms(ctx, [x, height - h - 24, w, h], rows, tick, {
      title,
      span: info.period * 8,
      maxTick: activity.to === undefined ? Infinity : activity.to - activity.from,
    });
  }

  return { graph, groups, io, select, paint, overlay, pulses, dispose: clearPulses };
}
