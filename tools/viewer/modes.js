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
// Planned modes register the same way: "die" (pad ring, bond pads, seal ring
// and passivation over the routed die; reads layout.macroClass and
// layout.obstructions), "wafer" (die instances and an impostor beyond a few
// dies), "subsystems" (cells grouped by hierarchical instance name, coloured
// and lifted through the stack look's per-owner aux table, as stages are), and
// "io" (a pad, its route and its driving cells highlighted through the owner
// tables). Camera targets resolve through layoutAnchor().
const VIEWER_MODES = {
  silicon: {
    label: "Silicon", lens: "top", labels: true,
    build(model, tables, { renderer, surface }) {
      const silicon = buildMicrographScene(model, tables, { renderer, surface });
      return {
        silicon, pickHeight: MICROGRAPH.cell.height / 2,
        view: settings => silicon.update(settings),
        render(camera) { renderer.setRenderTarget(null); renderer.render(silicon.scene, camera); },
        dispose: () => silicon.dispose()
      };
    }
  },
  stack: {
    label: "Stack", lens: "layered", labels: true,
    build(model, tables, { renderer, look, width, height, bloom }) {
      const silicon = buildStackScene(model, tables, look);
      const post = bloomPost(renderer, width, height, bloom);
      return {
        silicon, post, pickHeight: model.stack.H1,
        view({ scale = 1, wafer = 0, strip = 1e3 }, camera) {
          const s = THREE.MathUtils.lerp(scale, 1, wafer);
          silicon.update(camera, s, undefined, undefined, strip);
          return s;
        },
        render(camera, settings) { post.render(silicon.scene, camera, settings); },
        resize: (w, h) => post.setSize(w, h),
        dispose() {}
      };
    }
  }
};

// Named places on the die for cameras and selection: "die", "pin:<name>",
// "cell:<instance>", and "<class>:<instance>" for any LEF macro class such as
// "pad:" or "block:". Returns [xmin, ymin, xmax, ymax] in DEF microns.
function layoutAnchor(layout, name) {
  if (name === "die") return layout.die;
  const [kind, id] = [name.slice(0, name.indexOf(":")), name.slice(name.indexOf(":") + 1)];
  if (kind === "pin") {
    const pin = layout.pins.find(p => p[0] === id);
    return pin && [pin[1], pin[2], pin[1], pin[2]];
  }
  const cell = layout.cells.find(c => c[0] === id &&
    (kind === "cell" || layout.macroClass?.get(c[1])?.toLowerCase() === kind));
  return cell && [cell[2], cell[3], cell[2] + cell[4], cell[3] + cell[5]];
}
