"use strict";

// Read the rectilinear geometry emitted by OpenROAD. Coordinates in the
// returned model are microns; layer indices follow technology LEF stack order.
function parseLayout(def, lefFiles, selectedNets) {
  const clean = text => text.replace(/#[^\n]*/g, "");
  def = clean(def);
  if (!/^\s*END\s+DESIGN\s*$/m.test(def)) throw Error("Incomplete DEF: missing END DESIGN.");
  const lef = lefFiles.map(clean).join("\n");
  const layers = [null];
  const layerIds = new Map();
  const macros = new Map();
  const pinDirections = new Map();
  const terminals = new Map();
  const viaLayers = new Map();

  function layerId(name) {
    if (!layerIds.has(name)) throw Error("Missing LEF routing layer: " + name);
    return layerIds.get(name);
  }

  for (const [, kind, name, body] of lef.matchAll(/^\s*(LAYER|MACRO|VIA)\s+(\S+)([\s\S]*?)^\s*END\s+\2\s*$/gm)) {
    if (kind === "LAYER" && /\bTYPE\s+ROUTING\s*;/.test(body)) {
      const width = body.match(/\bWIDTH\s+([\d.eE+-]+)\s*;/);
      if (!width) throw Error("Missing routing width for " + name);
      layerIds.set(name, layers.length);
      layers.push({ name, width: Number(width[1]) });
    } else if (kind === "MACRO") {
      const size = body.match(/\bSIZE\s+(\S+)\s+BY\s+(\S+)\s*;/);
      if (size) macros.set(name, size.slice(1).map(Number));
      if (selectedNets) {
        const directions = new Map();
        for (const [, pin, details] of body.matchAll(/^\s*PIN\s+(\S+)\s*$(.*?)^\s*END\s+\1\s*$/gms))
          directions.set(pin, details.match(/\bDIRECTION\s+(\w+)/)?.[1]);
        pinDirections.set(name, directions);
      }
    } else if (kind === "VIA") {
      viaLayers.set(name, Array.from(body.matchAll(/\bLAYER\s+(\S+)\s*;/g), m => m[1]));
    }
  }

  if (!layerIds.size) throw Error("Add the technology LEF with routing layer definitions.");
  if (!macros.size && /\bCOMPONENTS\s+[1-9]/.test(def)) throw Error("Add the cell LEF with macro definitions.");

  function entries(section) {
    const match = def.match(new RegExp("^\\s*" + section + "\\s+(\\d+)\\s*;([\\s\\S]*?)^\\s*END\\s+" + section + "\\b", "m"));
    if (!match) {
      if (new RegExp("^\\s*" + section + "\\s+\\d+\\b", "m").test(def)) {
        throw Error("Incomplete DEF section: " + section);
      }
      return [];
    }
    const rows = match[2].split(";").map(row => row.trim()).filter(Boolean);
    if (rows.length !== Number(match[1])) throw Error("Incomplete DEF section: " + section);
    return rows;
  }

  const name = def.match(/\bDESIGN\s+(\S+)\s*;/)?.[1];
  const units = Number(def.match(/\bUNITS\s+DISTANCE\s+MICRONS\s+(\d+)/)?.[1]);
  const die = (def.match(/\bDIEAREA\s+([^;]+);/)?.[1].match(/-?\d+/g) || []).map(n => Number(n) / units);
  if (!name || !units || die.length !== 4 || die[2] <= die[0] || die[3] <= die[1]) {
    throw Error("Expected a DEF design with units and a rectangular DIEAREA.");
  }
  const placed = /\+\s+(?:PLACED|FIXED|COVER)\s+\(\s*(-?\d+)\s+(-?\d+)\s*\)\s+(\w+)/;
  const cells = entries("COMPONENTS").map(row => {
    const [, instance, master] = row.split(/\s+/);
    const pos = row.match(placed);
    if (!pos) throw Error("Component has no placement: " + instance);
    if (!macros.has(master)) throw Error("Missing cell LEF for " + master);
    const [w, h] = macros.get(master);
    const rotated = ["W", "E", "FW", "FE"].includes(pos[3]);
    return [instance, master, pos[1] / units, pos[2] / units, rotated ? h : w, rotated ? w : h];
  });
  const pins = entries("PINS").map(row => {
    const pin = row.split(/\s+/)[1];
    const pos = row.match(placed);
    const layer = row.match(/\+\s+LAYER\s+(\S+)/);
    if (!pos || !layer) throw Error("Missing pin placement or layer: " + pin);
    return [pin, pos[1] / units, pos[2] / units, layerId(layer[1]), row.match(/\+\s+DIRECTION\s+(\w+)/)?.[1] || "INOUT"];
  });
  for (const row of entries("VIAS")) {
    const generated = row.match(/\+\s+LAYERS\s+(\S+)\s+\S+\s+(\S+)/);
    viaLayers.set(row.split(/\s+/)[1], generated ? generated.slice(1) :
      Array.from(row.matchAll(/\+\s+RECT\s+(\S+)/g), m => m[1]));
  }
  const rules = new Map();
  for (const row of entries("NONDEFAULTRULES")) {
    rules.set(row.split(/\s+/)[1], new Map(Array.from(
      row.matchAll(/\+\s+LAYER\s+(\S+)\s+WIDTH\s+(\d+)/g), m => [m[1], m[2] / units])));
  }

  const instances = selectedNets && new Map(cells.map(c => [c[0], c]));
  const ports = selectedNets && new Map(pins.map(p => [p[0], p]));
  const nets = [];
  for (const section of ["NETS", "SPECIALNETS"]) {
    for (const row of entries(section)) {
      const net = row.split(/\s+/)[1];
      const key = net.replace(/\\([\[\]])/g, "$1");
      if (selectedNets?.has(key)) {
        const ends = [];
        for (const [, inst, pin] of row.split("+", 1)[0].matchAll(/\(\s+(\S+)\s+(\S+)\s+\)/g)) {
          if (inst === "PIN") {
            const port = ports.get(pin);
            if (port) ends.push([pin, port[1], port[2], port[4] === "INPUT" ? "source" : "port"]);
          } else {
            const cell = instances.get(inst);
            if (cell) ends.push([inst + "/" + pin, cell[2] + cell[4] / 2, cell[3] + cell[5] / 2,
              pinDirections.get(cell[1])?.get(pin) === "OUTPUT" ? "source" : "cell"]);
          }
        }
        terminals.set(key, ends);
      }
      const segments = [], vias = [];
      const rule = rules.get(row.match(/\+\s+NONDEFAULTRULE\s+(\S+)/)?.[1]);
      const paths = row.split(/(?:\+\s+(?:ROUTED|FIXED|COVER|SHIELD)\s+|\bNEW\s+)(\S+)\s+/);
      for (let i = 1; i < paths.length; i += 2) {
        const layerName = paths[i];
        let layer = layerId(layerName);
        const body = paths[i + 1];
        let width = Number(body.match(/^(\d+)\b/)?.[1]) / units ||
          (!/\bTAPER\b/.test(body) && rule?.get(layerName)) || layers[layer].width;
        let previous;
        for (const point of body.matchAll(/\(\s*(-?\d+|\*)\s+(-?\d+|\*)(?:\s+-?\d+)?\s*\)(?:\s+([\w./-]+))?/g)) {
          const pos = point.slice(1, 3).map((v, axis) => v === "*" ? previous?.[axis] : Number(v) / units);
          if (!pos.every(Number.isFinite)) throw Error("Invalid route coordinate on " + net);
          if (previous && (previous[0] !== pos[0] || previous[1] !== pos[1])) {
            if (previous[0] !== pos[0] && previous[1] !== pos[1]) throw Error("Non-Manhattan route on " + net);
            segments.push([layer, ...previous, ...pos, width]);
          }
          const via = point[3];
          if (via) {
            if (!viaLayers.has(via)) throw Error("Unsupported route token or missing via: " + via);
            const metals = viaLayers.get(via).filter(n => layerIds.has(n)).map(layerId);
            const lower = Math.min(...metals), upper = Math.max(...metals);
            if (upper !== lower + 1 || (layer !== lower && layer !== upper)) throw Error("Unsupported via stack: " + via);
            vias.push([lower, ...pos]);
            layer = layer === lower ? upper : lower;
            width = layers[layer].width;
          }
          previous = pos;
        }
      }
      nets.push([net, section === "SPECIALNETS", segments, vias]);
    }
  }
  return { name, die, layers, cells, pins, nets, terminals };
}

// The offline clip compiler consumes the same physical model as the viewer.
if (typeof module !== "undefined") module.exports = { parseLayout };
