"use strict";

// Published camera targets are bounds in DEF microns. Preserve the full DEF
// names alongside the short pad and bank names used in authored shots.
function layoutAnchors(layout, groups) {
  const anchors = Object.create(null);
  anchors.die = layout.die;
  for (const [name, x, y] of layout.pins) anchors["pin:" + name] = [x, y, x, y];
  for (const [name, master, x, y, w, h] of layout.cells) {
    const kind = layout.macroClass.get(master);
    const box = [x, y, x + w, y + h];
    if (kind === "PAD" && name.startsWith("pad_")) anchors["pad:" + padName(name)] = box;
    if (kind === "BLOCK") {
      anchors["macro:" + name] = box;
      const bank = name.replaceAll("\\", "").match(/bank_macro\[(\d+)\]\.ram$/);
      if (bank) anchors["macro:sram" + bank[1]] = box;
    }
    if (master === "RD_SILICON_ART") anchors["art:doom"] = box;
  }
  for (const [name, box] of subsystemBounds(layout, groups)) anchors["subsystem:" + name] = box;
  return anchors;
}

function layoutAnchor(layout, name, anchors = layoutAnchors(layout)) {
  if (Object.hasOwn(anchors, name)) return anchors[name];
  const split = name.indexOf(":");
  const kind = name.slice(0, split),
    id = name.slice(split + 1);
  const cell = layout.cells.find(
    ([instance, master]) =>
      instance === id && (kind === "cell" || layout.macroClass.get(master)?.toLowerCase() === kind),
  );
  if (cell) return [cell[2], cell[3], cell[2] + cell[4], cell[3] + cell[5]];
}

function anchoredKey(key, layout, anchors) {
  const box = layoutAnchor(layout, key.anchor, anchors);
  if (!box) throw Error("Unknown camera anchor " + key.anchor);
  const {
    distance,
    azimuth = keyDefault(FILM_KEYS, "azimuth"),
    elevation = keyDefault(FILM_KEYS, "elevation"),
    targetHeight = keyDefault(FILM_KEYS, "targetHeight"),
  } = key;
  if (
    "pos" in key ||
    "look" in key ||
    !Number.isFinite(distance) ||
    distance <= 0 ||
    !Number.isFinite(targetHeight) ||
    !Number.isFinite(azimuth) ||
    !Number.isFinite(elevation) ||
    elevation < 0 ||
    elevation > 90
  )
    throw Error("Invalid camera pose for " + key.anchor);
  const rad = Math.PI / 180,
    horizontal = distance * Math.cos(elevation * rad);
  const look = [(box[0] + box[2]) / 2, (box[1] + box[3]) / 2, targetHeight];
  const pos = [
    look[0] + horizontal * Math.sin(azimuth * rad),
    look[1] - horizontal * Math.cos(azimuth * rad),
    targetHeight + distance * Math.sin(elevation * rad),
  ];
  return { ...key, look, pos };
}
