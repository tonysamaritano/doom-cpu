"use strict";

// Groups of a routed netlist: which subsystem or pipeline stage each cell and
// net belongs to, and the connectivity questions the modes ask of it (fan-in
// and fan-out cones, clock-tree depth, the order a pulse takes along a route).
// Everything here reads the layout model (layout.js, parsed with terminals) and
// a data table; nothing names a concrete instance.

const unescapeNet = (name) => name.replace(/\\([\[\]])/g, "$1");
const isFlop = (master) => /^(DFF|SDFF|DLH|DLL)/.test(master);
const isClockBuffer = (master) => /^CLKBUF/.test(master);
const clockPin = (pin) => /^(CK|CLK|G|GN)$/.test(pin);

// Connectivity of the signal nets from DEF terminals. A net's driver is the
// cell whose LEF pin is an OUTPUT; top-level pins are kept apart in `ports`.
const supplyName = (name) => /^(VDD|VSS|GND|VCC)(IO)?$/i.test(name);
function padSupply(master) {
  const name = /(?:^|_)((?:VDD|VSS|GND|VCC)(?:IO)?)$/i.exec(master)?.[1];
  return name?.toUpperCase();
}

function netlistGraph(layout, { packagePorts = true } = {}) {
  const cellIndex = new Map(layout.cells.map((cell, i) => [cell[0], i]));
  const netIndex = new Map(),
    driver = new Map(),
    outputs = new Map(),
    inputs = new Map(),
    loads = new Map();
  const ports = new Map();
  const add = (map, k, v) => (map.get(k) ?? map.set(k, []).get(k)).push(v);
  const padClass = (cell) => /^PAD/.test(layout.macroClass?.get(layout.cells[cell][1]) ?? "");
  layout.nets.forEach(([name, special], index) => {
    if (special && (!packagePorts || supplyName(name))) return;
    const key = unescapeNet(name);
    if (netIndex.has(key)) throw Error("Ambiguous physical net: " + key);
    netIndex.set(key, index);
    const terminals = layout.terminals?.get(key) ?? [];
    const packageOutput =
      special &&
      terminals.some(([terminal, , , role]) => !terminal.includes("/") && role === "port");
    for (const [terminal, , , role] of terminals) {
      const slash = terminal.lastIndexOf("/");
      if (slash < 0) {
        add(ports, index, [terminal, role]);
        continue;
      }
      const cell = cellIndex.get(terminal.slice(0, slash));
      if (cell === undefined) continue;
      const pin = terminal.slice(slash + 1);
      if (role === "source" || (packageOutput && padClass(cell))) {
        driver.set(index, cell);
        add(outputs, cell, index);
      } else {
        add(inputs, cell, [index, pin]);
        add(loads, index, cell);
      }
    }
  });
  return { netIndex, driver, outputs, inputs, loads, ports, cellIndex };
}

// The register a flip-flop holds: the name of the net it drives, which may sit
// one buffer past it.
function registerName(layout, graph, cell) {
  const master = (c) => layout.cells[c][1];
  const plain = (index) => unescapeNet(layout.nets[index][0]);
  const nets = graph.outputs.get(cell) ?? [];
  const named = nets.map(plain).find((n) => !n.startsWith("_"));
  if (named) return named;
  for (const net of nets)
    for (const load of graph.loads.get(net) ?? [])
      if (/^(BUF|CLKBUF)_/.test(master(load))) {
        const name = (graph.outputs.get(load) ?? []).map(plain).find((n) => !n.startsWith("_"));
        if (name) return name;
      }
}

// Group registers by name and logic by the registers it computes. `rules`
// are [pattern, group of the flip-flop, group of the logic feeding it]. A
// breadth-first walk runs back from every register input through
// combinational logic; a gate reached from two groups at the same depth stays
// `other`. `fixed` cells keep their group and stop the walk. A net belongs to
// its driver; an undriven net to its loads when they agree.
function registerGroups(
  layout,
  graph,
  rules,
  other,
  fixed = new Map(),
  canonicalName = (name) => name,
) {
  const master = (cell) => layout.cells[cell][1];
  const cells = new Int8Array(layout.cells.length).fill(other);
  for (const [cell, group] of fixed) cells[cell] = group;
  const unclassified = [],
    seeds = [];
  layout.cells.forEach((_, cell) => {
    if (fixed.has(cell) || !isFlop(master(cell))) return;
    const name = registerName(layout, graph, cell);
    const rule = name && rules.find(([pattern]) => pattern.test(canonicalName(name)));
    if (!rule) {
      unclassified.push(name ?? layout.cells[cell][0]);
      return;
    }
    cells[cell] = rule[1];
    for (const [net, pin] of graph.inputs.get(cell) ?? [])
      if (!clockPin(pin)) seeds.push([net, rule[2]]);
  });
  const visited = new Set();
  let frontier = seeds.map(([net, group]) => [net, 1 << group]);
  while (frontier.length) {
    const claims = new Map();
    for (const [net, groups] of frontier) {
      const cell = graph.driver.get(net);
      if (
        cell === undefined ||
        visited.has(cell) ||
        fixed.has(cell) ||
        isFlop(master(cell)) ||
        isClockBuffer(master(cell))
      )
        continue;
      claims.set(cell, (claims.get(cell) ?? 0) | groups);
    }
    const next = [];
    for (const [cell, groups] of claims) {
      visited.add(cell);
      if ((groups & (groups - 1)) === 0) cells[cell] = Math.log2(groups);
      for (const [input] of graph.inputs.get(cell) ?? []) next.push([input, groups]);
    }
    frontier = next;
  }
  const nets = new Int8Array(layout.nets.length).fill(other);
  for (const [, index] of graph.netIndex) {
    const d = graph.driver.get(index);
    if (d !== undefined) {
      nets[index] = cells[d];
      continue;
    }
    const groups = new Set((graph.loads.get(index) ?? []).map((c) => cells[c]));
    if (groups.size === 1) nets[index] = [...groups][0];
  }
  return { cells, nets, unclassified };
}

// Subsystems from a data table (subsystems.js): instance rules first (macro
// class, master or instance name), then registers and their logic, then net
// name rules. Groups that match nothing in this layout are dropped from the
// legend but keep their index, so colours stay stable across designs.
function subsystemGroups(layout, graph, table) {
  const ids = table.groups.map((g) => g.id);
  const other = ids.indexOf("other");
  const group = (id) => {
    const i = ids.indexOf(id);
    if (i < 0) throw Error("Unknown subsystem " + id);
    return i;
  };
  const instances = table.instances.map((rule) => [
    rule,
    ...["class", "master", "instance"].map((key) => rule[key] && new RegExp(rule[key])),
  ]);
  const fixed = new Map();
  layout.cells.forEach(([instance, master], cell) => {
    const kind = layout.macroClass?.get(master) ?? "CORE";
    for (const [rule, kindPattern, masterPattern, instancePattern] of instances) {
      if (kindPattern && !kindPattern.test(kind)) continue;
      if (masterPattern && !masterPattern.test(master)) continue;
      if (instancePattern && !instancePattern.test(unescapeNet(instance))) continue;
      fixed.set(cell, group(rule.group));
      break;
    }
  });
  const rules = table.registers.map(([pattern, flop, logic]) => [
    new RegExp(pattern),
    group(flop),
    group(logic),
  ]);
  const { cells, nets, unclassified } = registerGroups(layout, graph, rules, other, fixed);
  const netRules = table.nets.map(([pattern, id]) => [new RegExp(pattern), group(id)]);
  for (const [name, index] of graph.netIndex) {
    const rule = netRules.find(([pattern]) => pattern.test(name));
    if (rule) nets[index] = rule[1];
  }
  const counts = ids.map(() => 0);
  layout.cells.forEach(([, master], cell) => {
    if (!fillerCell(master)) counts[cells[cell]]++;
  });
  return {
    name: "subsystems",
    ids,
    other,
    cells,
    nets,
    counts,
    unclassified,
    labels: table.groups.map((g) => g.label),
    colors: table.groups.map((g) => g.color),
    // Explode order: index in the stack, bottom first, for groups present here.
    order: table.groups.map((g) => g.explode ?? 0),
  };
}

// ---- Cones ---------------------------------------------------------------------
// The nets and cells within `depth` levels of a net: its driver and the
// logic feeding it (fan-in), its loads and what they drive (fan-out).
// Registers stop the walk, so a cone stays within one clock cycle.
function netCone(layout, graph, net, depth = 1) {
  const nets = new Map([[net, 0]]),
    cells = new Map();
  const master = (cell) => layout.cells[cell][1];
  let back = [net],
    forward = [net];
  for (let level = 1; level <= depth; ++level) {
    const nextBack = [],
      nextForward = [];
    for (const n of back) {
      const cell = graph.driver.get(n);
      if (cell === undefined || cells.has(cell)) continue;
      cells.set(cell, -level);
      if (isFlop(master(cell))) continue;
      for (const [input, pin] of graph.inputs.get(cell) ?? [])
        if (!clockPin(pin) && !nets.has(input)) {
          nets.set(input, -level);
          nextBack.push(input);
        }
    }
    for (const n of forward)
      for (const cell of graph.loads.get(n) ?? []) {
        if (cells.has(cell)) continue;
        cells.set(cell, level);
        if (isFlop(master(cell))) continue;
        for (const output of graph.outputs.get(cell) ?? [])
          if (!nets.has(output)) {
            nets.set(output, level);
            nextForward.push(output);
          }
      }
    back = nextBack;
    forward = nextForward;
  }
  return { nets, cells };
}

// ---- Clock tree ----------------------------------------------------------------
// Depth of every clock-tree buffer and net below the root: the root is the net
// a top-level input pin drives into clock buffers (or a named clock); depth
// grows by one through each buffer or inverter. Sinks (flip-flops) take the
// depth of the net that clocks them.
function clockTreeDepth(layout, graph, rootName) {
  const master = (cell) => layout.cells[cell][1];
  let root = graph.netIndex.get(rootName ?? (graph.netIndex.has("core_clk") ? "core_clk" : "clk"));
  if (root === undefined) {
    for (const [net, ends] of graph.ports) {
      if (!ends.some(([, role]) => role === "source")) continue;
      if (
        (graph.loads.get(net) ?? []).some(
          (cell) =>
            isClockBuffer(master(cell)) ||
            (graph.inputs.get(cell) ?? []).some(([n, pin]) => n === net && clockPin(pin)),
        )
      ) {
        root = net;
        break;
      }
    }
  }
  const nets = new Map(),
    cells = new Map();
  if (root === undefined) return { root: -1, nets, cells, depth: 0 };
  nets.set(root, 0);
  let frontier = [root],
    level = 0;
  while (frontier.length) {
    const next = [];
    ++level;
    for (const net of frontier)
      for (const cell of graph.loads.get(net) ?? []) {
        if (cells.has(cell)) continue;
        const m = master(cell);
        if (isClockBuffer(m) || /^(BUF|INV)_/.test(m)) {
          cells.set(cell, level);
          for (const out of graph.outputs.get(cell) ?? [])
            if (!nets.has(out)) {
              nets.set(out, level);
              next.push(out);
            }
        } else if ((graph.inputs.get(cell) ?? []).some(([n, pin]) => n === net && clockPin(pin)))
          cells.set(cell, level - 1);
      }
    frontier = next;
  }
  return { root, nets, cells, depth: Math.max(0, ...nets.values()) };
}

// ---- Route order ---------------------------------------------------------------
// Shortest routed distance from the driving pin. Same-layer segment endpoints
// join at T-junctions. A crossing on another layer only joins through a via.
function routeDistances(layout, net, sources) {
  const [, , segments, vias = []] = layout.nets[net];
  if (!sources?.length || !segments.length) return [];
  const points = [],
    byKey = new Map(),
    rows = new Map(),
    cols = new Map(),
    links = [];
  const add = (map, key, value) => {
    if (!map.has(key)) map.set(key, []);
    map.get(key).push(value);
  };
  const node = (layer, x, y) => {
    const key = [layer, x, y].join();
    if (byKey.has(key)) return byKey.get(key);
    const i = points.length;
    byKey.set(key, i);
    points.push([layer, x, y]);
    add(rows, [layer, y].join(), i);
    add(cols, [layer, x].join(), i);
    links.push([]);
    return i;
  };
  function join(a, b, length) {
    links[a].push([b, length]);
    links[b].push([a, length]);
  }
  segments.forEach(([layer, ax, ay, bx, by]) => {
    node(layer, ax, ay);
    node(layer, bx, by);
  });
  vias.forEach(([layer, x, y]) => join(node(layer, x, y), node(layer + 1, x, y), 0));
  // Project a terminal onto the closest conductor. Its physical pin can be
  // wider than the wire, so exact DEF coordinates need not coincide.
  const roots = sources.map(([x, y, pinLayer]) => {
    let best = null,
      distance = Infinity;
    const choose = (allowOtherLayers) => {
      for (const [layer, ax, ay, bx, by] of segments) {
        if (pinLayer !== undefined && !allowOtherLayers && layer !== pinLayer) continue;
        const px = Math.max(Math.min(ax, bx), Math.min(Math.max(ax, bx), x));
        const py = Math.max(Math.min(ay, by), Math.min(Math.max(ay, by), y));
        const d = Math.abs(px - x) + Math.abs(py - y);
        if (d < distance) {
          distance = d;
          best = [layer, px, py];
        }
      }
    };
    choose(false);
    if (!best) choose(true);
    return node(...best);
  });
  const runs = segments.map(([layer, ax, ay, bx, by]) => {
    const horizontal = ay === by,
      axis = horizontal ? 1 : 2;
    const lo = Math.min(horizontal ? ax : ay, horizontal ? bx : by);
    const hi = Math.max(horizontal ? ax : ay, horizontal ? bx : by);
    const line = (horizontal ? rows : cols).get([layer, horizontal ? ay : ax].join());
    const nodes = line
      .filter((i) => points[i][axis] >= lo && points[i][axis] <= hi)
      .sort((a, b) => points[a][axis] - points[b][axis]);
    for (let i = 1; i < nodes.length; ++i)
      join(nodes[i - 1], nodes[i], points[nodes[i]][axis] - points[nodes[i - 1]][axis]);
    return nodes;
  });
  const dist = new Float64Array(points.length).fill(Infinity);
  const heap = [];
  function push(item) {
    let i = heap.length;
    heap.push(item);
    while (i > 0) {
      const parent = (i - 1) >> 1;
      if (heap[parent][1] <= item[1]) break;
      heap[i] = heap[parent];
      i = parent;
    }
    heap[i] = item;
  }
  function pop() {
    const first = heap[0],
      tail = heap.pop();
    if (!heap.length) return first;
    let i = 0;
    while (i * 2 + 1 < heap.length) {
      let child = i * 2 + 1;
      if (child + 1 < heap.length && heap[child + 1][1] < heap[child][1]) ++child;
      if (heap[child][1] >= tail[1]) break;
      heap[i] = heap[child];
      i = child;
    }
    heap[i] = tail;
    return first;
  }
  for (const root of new Set(roots)) {
    dist[root] = 0;
    push([root, 0]);
  }
  while (heap.length) {
    const [a, distance] = pop();
    if (distance !== dist[a]) continue;
    for (const [b, length] of links[a])
      if (distance + length < dist[b]) {
        dist[b] = distance + length;
        push([b, dist[b]]);
      }
  }
  return runs.flatMap((run, i) => {
    const layer = segments[i][0];
    return run.slice(1).flatMap((b, j) => {
      const a = run[j];
      return Number.isFinite(dist[a]) && Number.isFinite(dist[b])
        ? [[layer, ...points[a].slice(1), ...points[b].slice(1), dist[a], dist[b]]]
        : [];
    });
  });
}

// Return the portion reached between two travelled distances, ordered from
// the driver toward its loads even when DEF listed the segment in reverse.
function clipRouteSegment(segment, tail, head) {
  let [layer, ax, ay, bx, by, da, db] = segment;
  if (da > db) {
    [ax, ay, bx, by] = [bx, by, ax, ay];
    [da, db] = [db, da];
  }
  if (tail > db || head < da || tail > head) return null;
  if (da === db) return [layer, ax, ay, bx, by];
  const lo = Math.max(0, (tail - da) / (db - da));
  const hi = Math.min(1, (head - da) / (db - da));
  return [
    layer,
    ax + (bx - ax) * lo,
    ay + (by - ay) * lo,
    ax + (bx - ax) * hi,
    ay + (by - ay) * hi,
  ];
}

// The point a net is driven from: its driving cell, or its input pin.
function netSource(layout, graph, net) {
  const name = unescapeNet(layout.nets[net][0]);
  const ends = layout.terminals.get(name) ?? [];
  const cell = graph.driver.get(net);
  const instance = cell === undefined ? undefined : layout.cells[cell][0];
  const source = ends.find(([terminal, , , role]) =>
    instance === undefined
      ? !terminal.includes("/") && role === "source"
      : terminal.slice(0, terminal.lastIndexOf("/")) === instance,
  );
  if (!source) return null;
  const [terminal, x, y, , layer] = source;
  return [x, y, layer ?? layout.pins.find((p) => p[0] === terminal)?.[3]];
}

// Bounding boxes keyed by subsystem id, in DEF microns.
// Exploded, each subsystem rides its own layer: one per explode rank present
// in this layout, SUBSYSTEM_LAYER × the die span apart at full explode. The
// viewer, the film's callouts and shot scripts all place subsystems with it.
const SUBSYSTEM_LAYER = 0.035;
function subsystemLayers(groups) {
  const present = [...new Set(groups.order.filter((_, i) => groups.counts[i]))].sort(
    (a, b) => a - b,
  );
  return groups.order.map((rank) => Math.max(0, present.indexOf(rank)));
}

function subsystemBounds(
  layout,
  groups = subsystemGroups(layout, netlistGraph(layout), SUBSYSTEMS),
) {
  const bounds = new Map();
  layout.cells.forEach(([, master, x, y, w, h], cell) => {
    if (fillerCell(master) || groups.cells[cell] === groups.other) return;
    const id = groups.ids[groups.cells[cell]];
    const [x0, y0, x1, y1] = bounds.get(id) ?? [x, y, x + w, y + h];
    bounds.set(id, [Math.min(x0, x), Math.min(y0, y), Math.max(x1, x + w), Math.max(y1, y + h)]);
  });
  return bounds;
}

// ---- I/O -----------------------------------------------------------------------
// Signal pads may be flattened beneath a wrapper instance such as pad_tx.io.
function padName(instance) {
  return unescapeNet(instance).replace(/^pad_/, "").replace(/\.io$/, "");
}
function padCell(layout, graph, id) {
  const cell = graph.cellIndex.get(id);
  if (cell !== undefined && /^PAD/.test(layout.macroClass.get(layout.cells[cell][1]) ?? ""))
    return cell;
  return layout.cells.findIndex(
    ([name, master]) =>
      /^PAD/.test(layout.macroClass.get(master) ?? "") &&
      (unescapeNet(name) === id || padName(name) === id),
  );
}

// Signal nets at an I/O: the net of a top-level pin, or every signal net on a
// pad instance. `anchor` is "pin:<name>" or "pad:<instance>".
function selectedSupply(layout, graph, anchor) {
  if (anchor.startsWith("pin:") && supplyName(anchor.slice(4))) return anchor.slice(4);
  if (!anchor.startsWith("pad:")) return undefined;
  const cell = padCell(layout, graph, anchor.slice(4));
  return cell >= 0 ? padSupply(layout.cells[cell][1]) : undefined;
}

function ioNets(layout, graph, anchor) {
  const [kind, id] = [anchor.slice(0, anchor.indexOf(":")), anchor.slice(anchor.indexOf(":") + 1)];
  const supply = selectedSupply(layout, graph, anchor);
  if (supply)
    return layout.nets.flatMap(([name, special], i) => (special && name === supply ? [i] : []));
  const nets = [];
  if (kind === "pin") {
    for (const [net, ends] of graph.ports) if (ends.some(([name]) => name === id)) nets.push(net);
  } else if (kind === "pad") {
    const cell = padCell(layout, graph, id);
    if (cell >= 0)
      nets.push(
        ...(graph.outputs.get(cell) ?? []),
        ...(graph.inputs.get(cell) ?? []).map(([net]) => net),
      );
  }
  return [...new Set(nets)];
}

// What an I/O selection lights: its nets at level 0, and the cones around
// them to `depth` levels (negative levels feed the I/O, positive ones are fed
// by it). Pads are cells and join at level 0.
function ioSelection(layout, graph, anchor, depth = 1) {
  const nets = new Map(),
    cells = new Map();
  for (const net of ioNets(layout, graph, anchor)) {
    const cone = netCone(layout, graph, net, depth);
    for (const [n, level] of cone.nets)
      if (!nets.has(n) || Math.abs(level) < Math.abs(nets.get(n))) nets.set(n, level);
    for (const [c, level] of cone.cells)
      if (!cells.has(c) || Math.abs(level) < Math.abs(cells.get(c))) cells.set(c, level);
  }
  if (anchor.startsWith("pad:")) {
    const cell = padCell(layout, graph, anchor.slice(4));
    if (cell >= 0) {
      cells.set(cell, 0);
      const bond = graph.cellIndex.get("IO_BOND_" + layout.cells[cell][0]);
      if (bond !== undefined) cells.set(bond, 0);
    }
  }
  return { anchor, depth, nets, cells };
}

// Every I/O a layout offers, for pickers and anchors: top-level pins, then pad
// instances (LEF class PAD with a signal net).
function ioList(layout, graph) {
  const names = new Set([...graph.ports.values()].flat().map(([name]) => name));
  const list = layout.pins
    .filter(([name]) => names.has(name) || supplyName(name))
    .map(([name, x, y, layer, direction]) => ({
      anchor: "pin:" + name,
      name,
      direction,
      x,
      y,
      layer,
    }));
  layout.cells.forEach(([instance, master, x, y, w, h], cell) => {
    if (!/^PAD/.test(layout.macroClass?.get(master) ?? "")) return;
    const supply = padSupply(master);
    if (!supply && !(graph.outputs.get(cell)?.length || graph.inputs.get(cell)?.length)) return;
    list.push({
      anchor: "pad:" + padName(instance),
      name: unescapeNet(instance),
      direction: supply ? "SUPPLY" : /_OUT/.test(master) ? "OUTPUT" : "INPUT",
      x: x + w / 2,
      y: y + h / 2,
      pad: true,
    });
  });
  return list;
}

// The centre of the densest patch of cells in a class, as a lookup over
// classes: `patch(wanted)` returns { at: [x, y], of: class } for the densest
// 3×3-bin patch whose class `wanted` accepts. Labels and callouts hang from it.
function densestPatches(layout, classOf, bin, fallback) {
  const grid = new Map();
  layout.cells.forEach(([, master, x, y, w, h], cell) => {
    if (fillerCell(master)) return;
    const key =
      classOf(cell) + "," + Math.floor((x + w / 2) / bin) + "," + Math.floor((y + h / 2) / bin);
    grid.set(key, (grid.get(key) ?? 0) + 1);
  });
  return (wanted) => {
    let best = [0, ...fallback, -1];
    for (const [key] of grid) {
      const [k, i, j] = key.split(",").map(Number);
      if (!wanted(k)) continue;
      let n = 0;
      for (let di = -1; di <= 1; ++di)
        for (let dj = -1; dj <= 1; ++dj) n += grid.get(k + "," + (i + di) + "," + (j + dj)) ?? 0;
      if (n > best[0]) best = [n, (i + 0.5) * bin, (j + 0.5) * bin, k];
    }
    return { at: best.slice(1, 3), of: best[3] };
  };
}

// Measured figures for a chip card: placed logic cells (fillers, taps and
// antenna cells excluded), die area and cells per subsystem.
function chipStats(layout, groups = subsystemGroups(layout, netlistGraph(layout), SUBSYSTEMS)) {
  const [x0, y0, x1, y1] = layout.die;
  const subsystems = Object.fromEntries(groups.ids.map((id, i) => [id, groups.counts[i]]));
  return {
    cells: groups.counts.reduce((a, b) => a + b, 0),
    area: ((x1 - x0) * (y1 - y0)) / 1e6,
    subsystems,
  };
}

// Subsystems that changed from chip `a` to chip `b`, largest growth first.
// The improved subsystem of a comparison is the first logic subsystem here:
// the clock tree, pad ring and unclassified cells never qualify.
const STRUCTURAL_SUBSYSTEMS = new Set(["clock", "io", "other"]);
function subsystemDeltas(a, b) {
  const ids = [...new Set([...Object.keys(a.subsystems), ...Object.keys(b.subsystems)])];
  return ids
    .map((id) => ({ id, from: a.subsystems[id] ?? 0, to: b.subsystems[id] ?? 0 }))
    .map((d) => ({ ...d, cells: d.to - d.from }))
    .filter((d) => d.cells !== 0)
    .sort((x, y) => y.cells - x.cells || x.id.localeCompare(y.id));
}
function improvedSubsystem(deltas) {
  return deltas.find((d) => d.cells > 0 && !STRUCTURAL_SUBSYSTEMS.has(d.id)) ?? null;
}
