"use strict";

// Keyframed cameras. A shot's `camera` list holds keys at time `t`; each
// property interpolates across only the keys that set it. Keys are in layout
// space: [DEF x, DEF y, height].
//
// Positions: between two anchored keys (or along a flight, camera/path.js)
// the camera follows a pose path that zooms exponentially and pans at a
// constant perceived speed, so one move can run from a gate to the full chip.
// Other keys follow a Catmull-Rom spline. Spans are eased so moves settle into
// holds; flights ease only at their ends. Scalars on keys inside a flight
// (fov, spacing, ...) follow the camera's progress along the path.
function cameraKeys(input) {
  const path = cameraPath(input);
  return {
    keys: path.keys,
    scalar: path.scalar,
    vector: path.scalar,
    step: path.step,
    spline: (name, t) => new THREE.Vector3(...path.at(t)[name === "pos" ? "eye" : "look"]),
  };
}

// Place a perspective camera on the keyed path at time t. `world` maps a
// layout-space point to the scene (stack.world).
function poseCamera(camera, keys, t, world) {
  const toScene = (v) => new THREE.Vector3(...world(v.x, v.y, v.z));
  aimCamera(camera, toScene(keys.spline("pos", t)), toScene(keys.spline("look", t)));
  camera.fov = keys.scalar("fov", t, keyDefault(FILM_KEYS, "fov"));
  frameOnScreen(camera, keys.scalar("screen", t, keyDefault(FILM_KEYS, "screen")));
}

// Put the camera at `eye` (scene space) looking at `look`. Near-vertical
// views keep die north up instead of rolling with the path. Every runtime
// aims through here: the film, the lineup's chip sprites and the director.
function aimCamera(camera, eye, look) {
  camera.position.copy(eye);
  const pitch = Math.abs(look.clone().sub(eye).normalize().y);
  camera.up.set(0, 1 - pitch * pitch, -pitch * pitch).normalize();
  camera.lookAt(look);
}

// Place the look point `screen` half-widths from the frame's centre (-1 left
// edge, 0 centre, 1 right edge) by shifting the lens, not turning the camera,
// so the subject keeps the same perspective on either side of the frame.
function frameOnScreen(camera, screen) {
  if (!screen) camera.clearViewOffset();
  else {
    const h = 1000,
      w = h * camera.aspect;
    camera.setViewOffset(w, h, (-screen * w) / 2, 0, w, h);
  }
}

// Clip planes fitted to the scene's bounds: `bounds` is { halfWidth,
// halfDepth, top, bottom } in scene units around the die centre. Near sits just in
// front of the closest point of the scene, far just past its farthest, so
// depth precision holds from a gate fly-by to the whole chip. Inside the
// bounds, near follows the camera's height above the substrate.
function fitClipPlanes(camera, bounds) {
  const { x, y, z } = camera.position;
  const height = Math.max(0.01, Math.min(1, Math.abs(y) * 0.004));
  if (bounds) {
    const { halfWidth: hw, halfDepth: hd, top, bottom = -0.5 } = bounds;
    const outside = Math.hypot(
      Math.max(0, Math.abs(x) - hw),
      Math.max(0, y - top, bottom - y),
      Math.max(0, Math.abs(z) - hd),
    );
    const farthest = Math.hypot(
      Math.abs(x) + hw,
      Math.max(Math.abs(y - top), Math.abs(y - bottom)),
      Math.abs(z) + hd,
    );
    camera.near = Math.max(height, outside * 0.6);
    camera.far = Math.max(camera.near * 2, farthest * 1.05 + 1);
  } else camera.near = height;
  camera.userData.clip = { near: camera.near, far: camera.far };
  camera.updateProjectionMatrix();
  camera.updateMatrixWorld();
}
