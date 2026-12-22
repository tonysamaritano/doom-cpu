"use strict";

// An orbit camera that blends between a perspective lens and an orthographic
// top view. `blend` 1 is the orthographic view straight down ("wafer"); 0 is
// the perspective orbit ("layered"). Both lenses frame the same area at the
// target plane, so blending between them keeps the framing stable.
function orbitCamera(size) {
  const camera = new THREE.Camera();
  const dieDistance = size * 1.25;
  let overview = 1;
  const perspective = new THREE.Matrix4();
  const target = new THREE.Vector3();
  const home = { theta: -0.33, phi: 0.7 };
  const state = {
    theta: 0,
    phi: 0,
    zoom: 1,
    blend: 1,
    top: true,
    layered: { ...home },
    viewHeight: size,
    animation: null,
  };

  // Keep the wafer in front of the perspective lens as it pulls back.
  // Below the die scale, further zoom is normal lens magnification.
  const distanceOf = () => (overview < 1 ? dieDistance / Math.min(1, state.zoom) : dieDistance);

  // framing: the fraction of the die's size shown at zoom 1.
  // Clip planes hug the die's bounding sphere: the stack's layers are tenths
  // of a micron apart, so a perspective depth range from 0.1 µm to beyond
  // the die blurred them into z-fighting sheets. The sphere also holds lifted
  // and exploded layers (up to ~0.45 of the die size).
  const bounds = size * 0.9;
  function project(w, h, framing) {
    const distance = distanceOf();
    let near, far;
    if (overview < 1) {
      near = Math.max(0.1, distance * 0.005);
      far = Math.max(size * 12, size / overview + distance + target.length());
    } else {
      const eye = camera.position.length();
      near = Math.max(distance * 0.05, eye - bounds);
      far = eye + bounds;
    }
    camera.userData.clip = { near, far };
    const aspect = w / h;
    const halfHeight =
      (size * (framing + 0.23 * (1 - state.blend))) / (Math.min(aspect, 1) * state.zoom);
    state.viewHeight = 2 * halfHeight;
    const halfWidth = halfHeight * aspect;
    const projection = camera.projectionMatrix;
    projection.makeOrthographic(-halfWidth, halfWidth, halfHeight, -halfHeight, near, far);
    // Normalize the perspective matrix at the target plane before blending.
    const nearScale = near / distance;
    perspective
      .makePerspective(
        -halfWidth * nearScale,
        halfWidth * nearScale,
        halfHeight * nearScale,
        -halfHeight * nearScale,
        near,
        far,
      )
      .multiplyScalar(1 / distance);
    for (let i = 0; i < projection.elements.length; i++) {
      projection.elements[i] = THREE.MathUtils.lerp(
        perspective.elements[i],
        projection.elements[i],
        state.blend,
      );
    }
    camera.projectionMatrixInverse.copy(projection).invert();
  }
  function place() {
    const offset = new THREE.Vector3().setFromSphericalCoords(
      distanceOf(),
      Math.max(0.0001, state.phi),
      state.theta,
    );
    camera.position.copy(target).add(offset);
    camera.lookAt(target);
    camera.updateMatrixWorld();
  }
  const orbit = {
    camera,
    state,
    get blend() {
      return state.blend;
    },
    get top() {
      return state.top;
    },
    project,
    place,
    overview(zoom) {
      if (zoom === overview) return;
      overview = zoom;
      orbit.reset();
    },
    zoom(factor) {
      state.zoom = THREE.MathUtils.clamp(state.zoom * factor, 0.55 * overview, 18);
      if (overview < 1) place();
    },
    pan(dx, dy, viewportHeight) {
      const scale = state.viewHeight / Math.max(1, viewportHeight);
      const right = new THREE.Vector3().setFromMatrixColumn(camera.matrixWorld, 0);
      const up = new THREE.Vector3().setFromMatrixColumn(camera.matrixWorld, 1);
      target.addScaledVector(right, -dx * scale).addScaledVector(up, dy * scale);
      place();
    },
    // In the top view a drag pans; otherwise it orbits.
    orbit(dx, dy, viewportHeight) {
      if (state.animation) return;
      if (state.top) return orbit.pan(dx, dy, viewportHeight);
      state.theta -= dx * 0.009;
      state.phi = THREE.MathUtils.clamp(state.phi - dy * 0.009, 0.06, 1.48);
      place();
    },
    // Animate to the top view or back to the last layered angle on `loop`.
    setView(top, loop, changed) {
      if (top === state.top) return;
      if (top && !state.animation) state.layered = { theta: state.theta, phi: state.phi };
      state.animation?.();
      state.top = top;
      const from = { theta: state.theta, phi: state.phi, blend: state.blend };
      const angle = (top ? 0 : state.layered.theta) - state.theta;
      const turn = Math.atan2(Math.sin(angle), Math.cos(angle));
      const start = performance.now();
      const duration = matchMedia("(prefers-reduced-motion: reduce)").matches ? 0 : 850;
      const step = (now) => {
        const t = duration ? THREE.MathUtils.clamp((now - start) / duration, 0, 1) : 1;
        const eased = t * t * (3 - 2 * t);
        state.theta = from.theta + turn * eased;
        state.phi = THREE.MathUtils.lerp(from.phi, top ? 0 : state.layered.phi, eased);
        state.blend = THREE.MathUtils.lerp(from.blend, Number(top), eased);
        place();
        changed();
        if (t >= 1) state.animation = null;
        return t < 1;
      };
      state.animation = loop.animate(step);
    },
    reset() {
      state.animation?.();
      state.animation = null;
      state.zoom = overview;
      target.set(0, 0, 0);
      state.layered = { ...home };
      state.theta = state.top ? 0 : home.theta;
      state.phi = state.top ? 0 : home.phi;
      state.blend = Number(state.top);
      place();
    },
  };
  place();
  return orbit;
}
