"use strict";

// The pad footprint and art are measured. The carrier, fan-out and vertical
// relief are illustrative. A bare core has no package or artificial pin ring.
function packageBounds(layout) {
  const [x, y, right, top] = layout.die;
  if (right - x !== top - y || !layout.cells.some((c) => c[1] === "RDIO45_BOND")) return null;
  return { margin: 133 * Math.sqrt((right - x) / 800), bottom: -145, top: 66 };
}

// Build only the long-shot detail from existing world-space specs. Keep the
// exact scene owner IDs so a trace and a picked net survive a mode change.
function packageDetail(model) {
  const { layout, stack, owners, macros } = model;
  const width = stack.size;
  const graph = netlistGraph(layout);
  const groups = subsystemGroups(layout, graph, SUBSYSTEMS);
  const texel = groups.ids.indexOf("texel");
  const data = {
    width,
    pads: [],
    ram: [],
    cells: [],
    vias: [],
    metal: [],
    readouts: [],
    art: macros.art.map(([x, z, w, h]) => [x, z, w, h]),
  };
  const slot = (owner) => owner + 1;
  const extra = (name) => owners.ownedNets.length + data.readouts.push(name);
  const output = new Map();
  for (const [net, cell] of graph.driver) {
    if (!output.has(cell) && owners.netOwner.has(net))
      output.set(cell, slot(owners.netOwner.get(net)));
  }
  const pads = new Map();
  for (const [name, ends] of layout.terminals) {
    const pad = ends.find(([pin]) => pin.startsWith("IO_BOND_") && pin.endsWith("/PAD"));
    if (pad && !/^V(DD|SS)(IO)?$/.test(name)) pads.set(pad[0].split("/")[0], unescapeNet(name));
  }
  layout.cells.forEach(([name, master, a, b, w, h], index) => {
    const pos = [a + w / 2 - stack.centerX, stack.centerY - b - h / 2, w, h];
    const tp = Number(groups.cells[index] === texel);
    if (master === "RDIO45_BOND") {
      const port = pads.get(name);
      data.pads.push([
        ...pos,
        port ? extra(port) : 0,
        Number(/^(rom_data|rx|clk|reset)/.test(port)),
      ]);
    } else if (master === "RD_SILICON_ART") data.plate = pos;
    else if (/^fakeram/i.test(master))
      data.ram.push([...pos, tp, extra("ram_ce:" + unescapeNet(name))]);
    else if (layout.macroClass.get(master) === "CORE" && !fillerCell(master))
      data.cells.push([...pos, Number(isFlop(master)), tp, output.get(index) ?? 0]);
  });
  for (const [x, z, w, h, , , owner, k, kind] of model.wires.lines) {
    const power = kind === KIND.power;
    if (kind !== KIND.signal && !power) continue;
    const length = Math.abs(w - h);
    if ((power && k === 1) || length < (power ? 20 : k < 4 ? width / 360 : 2)) continue;
    const extraWidth = Math.max(0, (power ? 0.42 : 0.37) - Math.min(w, h));
    data.metal.push([
      k,
      x,
      z,
      w + extraWidth,
      h + extraWidth,
      Number(power),
      Number(groups.nets[owners.ownedNets[owner]] === texel),
      slot(owner),
    ]);
  }
  for (const [x, z, , owner, , , , , k] of model.wires.vias) {
    if (k >= 3 && Math.trunc(x * 100 - z * 37) % 9 === 0) data.vias.push([k, x, z, slot(owner)]);
    if (data.vias.length === 7000) break;
  }
  data.signalCount = owners.ownedNets.length + data.readouts.length;
  data.hasTexel = data.ram.some((r) => r[4]);
  return data;
}
