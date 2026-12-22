"use strict";

// A mode is a preset over the shared modules: which look draws the scene
// model (material and passes), how the picture is finished (post), where the
// camera starts, and which overlays apply. Modes never own geometry or
// activity; they all read the scene model (scene/silicon.js) and the owner
// tables (activity.js), so a mode change keeps the layout, the activity and
// the selection.
//
// build(model, tables, context) returns an instance:
//   silicon             the scene and its uniforms
//   view(settings)      apply the app's view controls; returns the layer scale
//   render(camera, s)   draw one frame to the renderer's canvas
//   pickHeight          the plane cells are picked on
//   dispose()
//
const VIEWER_MODES = {
  silicon: {
    label: "Silicon",
    lens: "top",
    labels: true,
    build(model, tables, { renderer, surface }) {
      const silicon = buildMicrographScene(model, tables, { renderer, surface });
      return {
        silicon,
        pickHeight: MICROGRAPH.cell.height / 2,
        view(settings) {
          if (silicon.manufactured) silicon.manufactured.visible = false;
          return silicon.update(settings);
        },
        render(camera) {
          renderer.setRenderTarget(null);
          renderer.render(silicon.scene, camera);
        },
        dispose: () => silicon.dispose(),
      };
    },
  },
  stack: {
    label: "Stack",
    lens: "layered",
    labels: true,
    build(model, tables, { renderer, look, width, height, bloom, layerFilters }) {
      const silicon = buildStackScene(model, tables, look, { layerFilters });
      const post = bloomPost(renderer, width, height, bloom);
      return {
        silicon,
        post,
        pickHeight: model.stack.H1,
        view(settings, camera) {
          const { scale = 1, wafer = 0, strip = 1e3 } = settings;
          const s = THREE.MathUtils.lerp(scale, 1, wafer);
          silicon.update(camera, s, undefined, undefined, strip, settings);
          return s;
        },
        render(camera, settings) {
          post.render(silicon.scene, camera, settings);
        },
        resize: (w, h) => post.setSize(w, h),
        dispose() {
          silicon.dispose();
          post.dispose();
        },
      };
    },
  },
};

Object.assign(VIEWER_MODES, {
  die: { label: "Die", lens: "layered", build: (...args) => buildPackageScene(...args) },
  wafer: { label: "Wafer", lens: "top", build: (...args) => buildWaferScene(...args) },
});
// Signal modes darken the bare stack so their colours and pulses read.
for (const [name, label] of Object.entries({
  subsystems: "Subsystems",
  io: "I/O",
  cycle: "Cycles",
  "power-up": "Power-up",
}))
  VIEWER_MODES[name] = {
    ...VIEWER_MODES.stack,
    label,
    scene: "stack",
    signals: true,
    surface: 0.4,
    neutral: 0.18,
  };

// Apply a mode's surface finish to its scene (the app on a mode change, the
// film on every frame of a signal mode).
function applyModeFinish(name, uniforms) {
  if (!uniforms?.uSurface) return;
  const preset = VIEWER_MODES[name];
  uniforms.uSurface.value = preset.surface ?? 1;
  uniforms.uNeutral.value.x = preset.neutral ?? 1;
}

// One instance per preset scene. Signal modes share the stack, and the
// manufactured modes draw over the same live micrograph.
function modeScenes(model, tables, context) {
  const built = new Map();
  function get(name) {
    const preset = VIEWER_MODES[name];
    if (!preset?.build) throw Error("Unknown viewer mode " + name);
    const scene = preset.scene ?? name;
    if (!built.has(scene))
      built.set(scene, preset.build(model, tables, { ...context, getScene: get }));
    return built.get(scene);
  }
  return {
    get,
    dispose() {
      for (const instance of [...built.values()].reverse()) instance.dispose();
      built.clear();
    },
  };
}
