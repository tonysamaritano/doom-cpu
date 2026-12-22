"use strict";

const placementAxes = {
  N: [1, 0, 0, 1],
  S: [-1, 0, 0, -1],
  FN: [-1, 0, 0, 1],
  FS: [1, 0, 0, -1],
  W: [0, 1, -1, 0],
  E: [0, -1, 1, 0],
  FW: [0, -1, -1, 0],
  FE: [0, 1, 1, 0],
};

function placementTransform(layout, index) {
  const [, , x, y, w, h] = layout.cells[index];
  const [a, b, c, d] = placementAxes[layout.orientations[index]];
  return [a, b, c, d, x + (a < 0 || c < 0 ? w : 0), y + (b < 0 || d < 0 ? h : 0)];
}

// Physical-only cells: fill, well taps and antenna diodes carry no logic.
const fillerCell = (master) => /^(FILLCELL|TAPCELL|ANTENNA)/.test(master);

// Read the rectilinear geometry emitted by OpenROAD. Coordinates in the
// returned model are microns; layer indices follow technology LEF stack order.
// Every placed instance is a cell, whatever its LEF CLASS: standard cells,
// pad and corner cells, hard macros such as SRAMs, and artwork blocks.
// `macroClass` keeps the class so a renderer can treat them differently, and
// `obstructions` keeps OBS shapes, which describe blocked area, not devices.
function parseLayout(def, lefFiles, selectedNets) {
  const clean = (text) => text.replace(/#[^\n]*/g, "");
  def = clean(def);
  if (!/^\s*END\s+DESIGN\s*$/m.test(def)) throw Error("Incomplete DEF: missing END DESIGN.");
  const lef = lefFiles.map(clean).join("\n");
  const layers = [null];
  const layerIds = new Map();
  const macros = new Map();
  const pinDirections = new Map(),
    pinCentres = new Map();
  const terminals = new Map();
  const cellArtwork = new Map();
  const obstructions = new Map();
  const macroClass = new Map();
  // Cut width between routing layer i and i + 1, indexed by the lower layer.
  const cuts = [null];
  const orientations = [];
  const viaLayers = new Map();

  function layerId(name) {
    if (!layerIds.has(name)) throw Error("Missing LEF routing layer: " + name);
    return layerIds.get(name);
  }

  for (const [, kind, name, body] of lef.matchAll(
    /^\s*(LAYER|MACRO|VIA)\s+(\S+)([\s\S]*?)^\s*END\s+\2\s*$/gm,
  )) {
    if (kind === "LAYER" && /\bTYPE\s+ROUTING\s*;/.test(body)) {
      const width = body.match(/\bWIDTH\s+([\d.eE+-]+)\s*;/);
      if (!width) throw Error("Missing routing width for " + name);
      layerIds.set(name, layers.length);
      const bottom = body.match(/^\s*HEIGHT\s+([\d.eE+-]+)\s*;/m);
      const thick = body.match(/^\s*THICKNESS\s+([\d.eE+-]+)\s*;/m);
      const previous = layers[layers.length - 1];
      layers.push({
        name,
        width: Number(width[1]),
        height: bottom
          ? Number(bottom[1])
          : previous
            ? previous.height + previous.thickness + 0.12
            : 0.37,
        thickness: thick ? Number(thick[1]) : 0.13,
        estimated: !bottom || !thick,
      });
    } else if (kind === "LAYER" && /\bTYPE\s+CUT\s*;/.test(body)) {
      const width = body.match(/\bWIDTH\s+([\d.eE+-]+)\s*;/);
      if (layers.length > 1 && width) cuts[layers.length - 1] = Number(width[1]);
    } else if (kind === "MACRO") {
      macroClass.set(name, body.match(/^\s*CLASS\s+(\w+)/m)?.[1].toUpperCase() ?? "CORE");
      const size = body.match(/\bSIZE\s+(\S+)\s+BY\s+(\S+)\s*;/);
      if (selectedNets) {
        const directions = new Map();
        const centres = new Map();
        for (const [, pin, details] of body.matchAll(
          /^\s*PIN\s+(\S+)\s*$(.*?)^\s*END\s+\1\s*$/gms,
        )) {
          directions.set(pin, details.match(/\bDIRECTION\s+(\w+)/)?.[1]);
          let layer;
          for (const [, kind, args] of details.matchAll(/\b(LAYER|RECT)\s+([^;]+);/g)) {
            if (kind === "LAYER") layer = layerIds.get(args.trim().split(/\s+/)[0]);
            else if (layer !== undefined && !centres.has(pin)) {
              const [x0, y0, x1, y1] = args.trim().split(/\s+/).map(Number);
              if ([x0, y0, x1, y1].every(Number.isFinite))
                centres.set(pin, [(x0 + x1) / 2, (y0 + y1) / 2, layer]);
            }
          }
        }
        pinCentres.set(name, centres);
        pinDirections.set(name, directions);
      }
      if (size) {
        macros.set(name, size.slice(1).map(Number));
        const shapes = [];
        // PORT describes conducting pin shapes. OBS is a routing exclusion
        // and cannot establish the shape of the device underneath it.
        for (const [, port] of body.matchAll(/^\s*PORT\s*$([\s\S]*?)^\s*END\s*$/gm)) {
          let layer;
          for (const [, kind, args] of port.matchAll(/\b(LAYER|RECT|POLYGON)\s+([^;]+);/g)) {
            if (kind === "LAYER") {
              layer = args.trim().split(/\s+/)[0];
              continue;
            }
            const coords = args.trim().split(/\s+/).map(Number);
            if (
              layer &&
              coords.every(Number.isFinite) &&
              (kind === "RECT"
                ? coords.length === 4
                : coords.length >= 6 && coords.length % 2 === 0)
            )
              shapes.push({ layer, coords });
          }
        }
        cellArtwork.set(name, shapes);
        const blocked = [];
        for (const [, obs] of body.matchAll(/^\s*OBS\s*$([\s\S]*?)^\s*END\s*$/gm)) {
          let layer;
          for (const [, kind, args] of obs.matchAll(/\b(LAYER|RECT)\s+([^;]+);/g)) {
            if (kind === "LAYER") layer = args.trim().split(/\s+/)[0];
            else {
              const coords = args.trim().split(/\s+/).map(Number);
              if (layer && coords.length === 4 && coords.every(Number.isFinite))
                blocked.push({ layer, coords });
            }
          }
        }
        if (blocked.length) obstructions.set(name, blocked);
      }
    } else if (kind === "VIA") {
      viaLayers.set(
        name,
        Array.from(body.matchAll(/\bLAYER\s+(\S+)\s*;/g), (m) => m[1]),
      );
    }
  }

  if (!layerIds.size) throw Error("Add the technology LEF with routing layer definitions.");
  if (!macros.size && /\bCOMPONENTS\s+[1-9]/.test(def))
    throw Error("Add the cell LEF with macro definitions.");

  function entries(section) {
    const match = def.match(
      new RegExp(
        "^\\s*" + section + "\\s+(\\d+)\\s*;([\\s\\S]*?)^\\s*END\\s+" + section + "\\b",
        "m",
      ),
    );
    if (!match) {
      if (new RegExp("^\\s*" + section + "\\s+\\d+\\b", "m").test(def)) {
        throw Error("Incomplete DEF section: " + section);
      }
      return [];
    }
    const rows = match[2]
      .split(";")
      .map((row) => row.trim())
      .filter(Boolean);
    if (rows.length !== Number(match[1])) throw Error("Incomplete DEF section: " + section);
    return rows;
  }

  const name = def.match(/\bDESIGN\s+(\S+)\s*;/)?.[1];
  const units = Number(def.match(/\bUNITS\s+DISTANCE\s+MICRONS\s+(\d+)/)?.[1]);
  const die = (def.match(/\bDIEAREA\s+([^;]+);/)?.[1].match(/-?\d+/g) || []).map(
    (n) => Number(n) / units,
  );
  if (!name || !units || die.length !== 4 || die[2] <= die[0] || die[3] <= die[1]) {
    throw Error("Expected a DEF design with units and a rectangular DIEAREA.");
  }
  const placed = /\+\s+(?:PLACED|FIXED|COVER)\s+\(\s*(-?\d+)\s+(-?\d+)\s*\)\s+(\w+)/;
  const cells = entries("COMPONENTS").map((row) => {
    const [, instance, master] = row.split(/\s+/);
    const pos = row.match(placed);
    if (!pos) throw Error("Component has no placement: " + instance);
    if (!macros.has(master)) throw Error("Missing cell LEF for " + master);
    const [w, h] = macros.get(master);
    if (!Object.hasOwn(placementAxes, pos[3])) throw Error("Unknown DEF orientation: " + pos[3]);
    const rotated = placementAxes[pos[3]][0] === 0;
    orientations.push(pos[3]);
    return [instance, master, pos[1] / units, pos[2] / units, rotated ? h : w, rotated ? w : h];
  });
  const pins = entries("PINS").map((row) => {
    const pin = row.split(/\s+/)[1];
    const pos = row.match(placed);
    const layer = row.match(/\+\s+LAYER\s+(\S+)/);
    if (!pos || !layer) throw Error("Missing pin placement or layer: " + pin);
    return [
      pin,
      pos[1] / units,
      pos[2] / units,
      layerId(layer[1]),
      row.match(/\+\s+DIRECTION\s+(\w+)/)?.[1] || "INOUT",
    ];
  });
  for (const row of entries("VIAS")) {
    const generated = row.match(/\+\s+LAYERS\s+(\S+)\s+\S+\s+(\S+)/);
    viaLayers.set(
      row.split(/\s+/)[1],
      generated ? generated.slice(1) : Array.from(row.matchAll(/\+\s+RECT\s+(\S+)/g), (m) => m[1]),
    );
  }
  const rules = new Map();
  for (const row of entries("NONDEFAULTRULES")) {
    rules.set(
      row.split(/\s+/)[1],
      new Map(
        Array.from(row.matchAll(/\+\s+LAYER\s+(\S+)\s+WIDTH\s+(\d+)/g), (m) => [
          m[1],
          m[2] / units,
        ]),
      ),
    );
  }

  const instances = selectedNets && new Map(cells.map((cell, i) => [cell[0], i]));
  const ports = selectedNets && new Map(pins.map((p) => [p[0], p]));
  const fills = [];
  for (const row of entries("FILLS")) {
    const kind = row.match(/^-\s+LAYER\s+(\S+)\s+([\s\S]+)$/);
    if (!kind) throw Error("Unsupported DEF fill geometry");
    const rectangles = /RECT\s+\(\s*(-?\d+)\s+(-?\d+)\s*\)\s*\(\s*(-?\d+)\s+(-?\d+)\s*\)/g;
    if (kind[2].replace(rectangles, "").trim()) throw Error("Unsupported DEF fill geometry");
    for (const match of kind[2].matchAll(rectangles)) {
      const [x1, y1, x2, y2] = match.slice(1).map((n) => Number(n) / units);
      if (x2 <= x1 || y2 <= y1) throw Error("Invalid DEF fill rectangle");
      fills.push([layerId(kind[1]), x1, y1, x2, y2]);
    }
  }
  const nets = [];
  for (const section of ["NETS", "SPECIALNETS"]) {
    for (const row of entries(section)) {
      const net = row.split(/\s+/)[1];
      const key = net.replace(/\\([\[\]])/g, "$1");
      if (selectedNets === true || selectedNets?.has(key)) {
        const ends = [];
        for (const [, inst, pin] of row.split("+", 1)[0].matchAll(/\(\s+(\S+)\s+(\S+)\s+\)/g)) {
          if (inst === "PIN") {
            const port = ports.get(pin);
            if (port) {
              const end = [pin, port[1], port[2], port[4] === "INPUT" ? "source" : "port"];
              if (selectedNets === true) end.push(port[3]);
              ends.push(end);
            }
          } else {
            const index = instances.get(inst);
            if (index === undefined) continue;
            const [, master, x, y, w, h] = cells[index];
            const role = pinDirections.get(master)?.get(pin) === "OUTPUT" ? "source" : "cell";
            const centre = pinCentres.get(master)?.get(pin);
            if (centre && selectedNets === true) {
              const [u, v, layer] = centre;
              const [a, b, c, d] = placementAxes[orientations[index]];
              ends.push([
                inst + "/" + pin,
                x + (a < 0 || c < 0 ? w : 0) + a * u + c * v,
                y + (b < 0 || d < 0 ? h : 0) + b * u + d * v,
                role,
                layer,
              ]);
            } else ends.push([inst + "/" + pin, x + w / 2, y + h / 2, role]);
          }
        }
        terminals.set(key, ends);
      }
      const segments = [],
        vias = [];
      const rule = rules.get(row.match(/\+\s+NONDEFAULTRULE\s+(\S+)/)?.[1]);
      const paths = row.split(/(?:\+\s+(?:ROUTED|FIXED|COVER|SHIELD)\s+|\bNEW\s+)(\S+)\s+/);
      for (let i = 1; i < paths.length; i += 2) {
        const layerName = paths[i];
        let layer = layerId(layerName);
        const body = paths[i + 1];
        let width =
          Number(body.match(/^(\d+)\b/)?.[1]) / units ||
          (!/\bTAPER\b/.test(body) && rule?.get(layerName)) ||
          layers[layer].width;
        let previous;
        for (const point of body.matchAll(
          /\(\s*(-?\d+|\*)\s+(-?\d+|\*)(?:\s+-?\d+)?\s*\)(?:\s+([\w./-]+))?/g,
        )) {
          const pos = point
            .slice(1, 3)
            .map((v, axis) => (v === "*" ? previous?.[axis] : Number(v) / units));
          if (!pos.every(Number.isFinite)) throw Error("Invalid route coordinate on " + net);
          if (previous && (previous[0] !== pos[0] || previous[1] !== pos[1])) {
            if (previous[0] !== pos[0] && previous[1] !== pos[1])
              throw Error("Non-Manhattan route on " + net);
            segments.push([layer, ...previous, ...pos, width]);
          }
          const via = point[3];
          if (via) {
            if (!viaLayers.has(via)) throw Error("Unsupported route token or missing via: " + via);
            const metals = viaLayers
              .get(via)
              .filter((n) => layerIds.has(n))
              .map(layerId);
            const lower = Math.min(...metals),
              upper = Math.max(...metals);
            if (upper !== lower + 1 || (layer !== lower && layer !== upper))
              throw Error("Unsupported via stack: " + via);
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
  return {
    name,
    die,
    layers,
    cuts,
    cells,
    pins,
    fills,
    nets,
    terminals,
    cellArtwork,
    obstructions,
    macroClass,
    orientations,
  };
}
