"use strict";

// Node access to the viewer's model scripts. The browser loads them as plain
// scripts sharing one global scope; here they run the same way, in this
// process's realm, so the offline compilers use the exact code the pages run.
const { readFileSync, createReadStream } = require("node:fs");
const { join } = require("node:path");
const vm = require("node:vm");
const { inflateRawSync, gzipSync } = require("node:zlib");
const { createHash } = require("node:crypto");
const modules = require("./modules.js");

const loaded = new Set();
function load(file) {
  if (loaded.has(file)) return;
  vm.runInThisContext(readFileSync(join(__dirname, file), "utf8"), {
    filename: join(__dirname, file),
  });
  loaded.add(file);
}
for (const file of modules.model) load(file);
load("bundle.js");
load("modes.js");
const symbol = (name) => vm.runInThisContext(name);

// Read a bundle ZIP from disk: { def, libraries, names }.
function readBundle(path) {
  const entries = symbol("zipEntries")(new Uint8Array(readFileSync(path)));
  const files = symbol("bundleFiles")(entries.map((e) => e.name));
  const byName = new Map(entries.map((e) => [e.name, e]));
  const text = (name) => {
    const entry = byName.get(name);
    return Buffer.from(entry.method === 0 ? entry.data : inflateRawSync(entry.data)).toString(
      "utf8",
    );
  };
  return {
    def: text(files.def),
    libraries: files.lefs.map(text),
    names: [files.def, ...files.lefs],
  };
}

async function digest(path) {
  const hash = createHash("sha256");
  for await (const chunk of createReadStream(path)) hash.update(chunk);
  return hash.digest("hex");
}

// The inverse of bundle.js unpackEmbedded: gzip, then base64.
const packEmbedded = (text) => gzipSync(Buffer.from(text), { level: 9 }).toString("base64");

// Source of viewer scripts for inlining into a self-contained page.
const source = (file) => readFileSync(join(__dirname, file), "utf8");

module.exports = {
  layoutAnchors: symbol("layoutAnchors"),
  layoutAnchor: symbol("layoutAnchor"),
  netlistGraph: symbol("netlistGraph"),
  registerGroups: symbol("registerGroups"),
  subsystemGroups: symbol("subsystemGroups"),
  subsystemBounds: symbol("subsystemBounds"),
  subsystemLayers: symbol("subsystemLayers"),
  SUBSYSTEM_LAYER: symbol("SUBSYSTEM_LAYER"),
  resolveLineupShot: symbol("resolveLineupShot"),
  FILM_KEYS: symbol("FILM_KEYS"),
  LINEUP_RING_KEYS: symbol("LINEUP_RING_KEYS"),
  LINEUP_VIEW_KEYS: symbol("LINEUP_VIEW_KEYS"),
  SHOT_KEY_TABLES: symbol("SHOT_KEY_TABLES"),
  keyDefault: symbol("keyDefault"),
  checkShotKey: symbol("checkShotKey"),
  shotKeyReference: symbol("shotKeyReference"),
  filmModeAt: symbol("filmModeAt"),
  densestPatches: symbol("densestPatches"),
  chipStats: symbol("chipStats"),
  subsystemDeltas: symbol("subsystemDeltas"),
  improvedSubsystem: symbol("improvedSubsystem"),
  SUBSYSTEMS: symbol("SUBSYSTEMS"),
  clockTreeDepth: symbol("clockTreeDepth"),
  routeDistances: symbol("routeDistances"),
  clipRouteSegment: symbol("clipRouteSegment"),
  ioList: symbol("ioList"),
  ioSelection: symbol("ioSelection"),
  readBundle,
  digest,
  packEmbedded,
  source,
  modules,
  sceneModel: symbol("sceneModel"),
  packageBounds: symbol("packageBounds"),
  packageDetail: symbol("packageDetail"),
  parseLayout: symbol("parseLayout"),
  placementTransform: symbol("placementTransform"),
  fillerCell: symbol("fillerCell"),
  layerStack: symbol("layerStack"),
  KIND: symbol("KIND"),
  MICROGRAPH: symbol("MICROGRAPH"),
  zipEntries: symbol("zipEntries"),
  bundleFiles: symbol("bundleFiles"),
  openBundle: symbol("openBundle"),
  resolveFilmShot: symbol("resolveFilmShot"),
  filmTickAt: symbol("filmTickAt"),
  shotTimeline: symbol("shotTimeline"),
  traceTick: symbol("traceTick"),
  sample: symbol("sample"),
  representativeFrontEnd: symbol("representativeFrontEnd"),
  sceneOwners: symbol("sceneOwners"),
  wireSpecs: symbol("wireSpecs"),
  cellSpecs: symbol("cellSpecs"),
  pinSpecs: symbol("pinSpecs"),
  // Camera paths, for reviewing shots offline (tools/film/review.mjs).
  camera: {
    anchoredKey: symbol("anchoredKey"),
    cameraPath: symbol("cameraPath"),
    pathMotion: symbol("pathMotion"),
    poseEye: symbol("poseEye"),
    poseOfKey: symbol("poseOfKey"),
  },
};
