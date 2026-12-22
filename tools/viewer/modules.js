"use strict";

// The viewer's scripts in load order, declared once. index.html loads them,
// tools/film/build.mjs inlines them into a film page, node.cjs evaluates the
// browser-independent ones for the offline compilers, and CMake depends on the
// directory. Scripts share one global scope, as plain <script> tags do.
const VIEWER_MODULES = {
  // Layout, stack and time: no browser APIs at load or call time.
  model: [
    "layout.js",
    "stack.js",
    "render-defaults.js",
    "shot-keys.js",
    "timeline.js",
    "scene/frontend.js",
    "scene/specs.js",
    "scene/package.js",
    "subsystems.js",
    "groups.js",
    "waveform.js",
    "signal-modes.js",
    "camera/anchors.js",
    "camera/path.js",
  ],
  // Rendering and interaction shared by the app and the film.
  core: [
    "vendor/three.min.js",
    "bundle.js",
    "activity.js",
    "scene/shading.js",
    "scene/passes.js",
    "scene/micrograph.js",
    "scene/silicon.js",
    "scene/surfaces.js",
    "scene/after-dark.js",
    "post.js",
    "camera/keys.js",
    "camera/orbit.js",
    "camera/director.js",
    "overlay/hud.js",
    "overlay/labels.js",
    "pick.js",
    "modes.js",
  ],
  // Entry points.
  app: ["surfaces/rd32i-wafer.js", "app.js"],
  film: ["film.js"],
  lineup: ["lineup.js"],
};

if (typeof module !== "undefined") module.exports = VIEWER_MODULES;
