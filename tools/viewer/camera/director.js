"use strict";

// Free flight for directing shots. C toggles it: drag to look, WASD to fly,
// Q/E down/up, the wheel sets speed, Shift flies faster. K records the current
// view as a camera key in layout space, ready to paste into a shot.
function freeFlight(element, camera, { layoutPoint, onKey, ignore = () => false }) {
  const free = { on: false, pos: new THREE.Vector3(), yaw: 0, pitch: 0, fov: 45, speed: 4 };
  const held = new Set();
  function grab() {
    free.pos.copy(camera.position);
    const e = new THREE.Euler().setFromQuaternion(camera.quaternion, "YXZ");
    free.yaw = e.y;
    free.pitch = e.x;
    free.fov = camera.fov;
  }
  addEventListener("keydown", (e) => {
    if (ignore(e)) return;
    held.add(e.code);
    if (e.code === "KeyC") {
      if (!free.on) grab();
      free.on = !free.on;
    }
    if (e.code === "KeyK") {
      const look = camera.position
        .clone()
        .add(
          camera
            .getWorldDirection(new THREE.Vector3())
            .multiplyScalar(Math.max(2, Math.abs(camera.position.y) * 1.5)),
        );
      onKey({
        pos: layoutPoint(camera.position.toArray()),
        look: layoutPoint(look.toArray()),
        fov: +camera.fov.toFixed(1),
      });
    }
  });
  addEventListener("keyup", (e) => held.delete(e.code));
  addEventListener("wheel", (e) => {
    free.speed = Math.min(200, Math.max(0.2, free.speed * Math.exp(-e.deltaY * 0.002)));
  });
  let drag;
  element.addEventListener("pointerdown", (e) => {
    drag = [e.clientX, e.clientY];
    element.setPointerCapture(e.pointerId);
  });
  element.addEventListener("pointerup", () => {
    drag = null;
  });
  element.addEventListener("pointermove", (e) => {
    if (!drag || !free.on) return;
    free.yaw -= (e.clientX - drag[0]) * 0.004;
    free.pitch = Math.max(-1.55, Math.min(1.55, free.pitch - (e.clientY - drag[1]) * 0.004));
    drag = [e.clientX, e.clientY];
  });
  return {
    get on() {
      return free.on;
    },
    get speed() {
      return free.speed;
    },
    // Advance by dt seconds and apply to the camera; false when not flying.
    step(dt) {
      if (!free.on) return false;
      const forward = new THREE.Vector3(-Math.sin(free.yaw), 0, -Math.cos(free.yaw));
      const right = new THREE.Vector3(-forward.z, 0, forward.x);
      const move = new THREE.Vector3();
      if (held.has("KeyW")) move.add(forward);
      if (held.has("KeyS")) move.sub(forward);
      if (held.has("KeyD")) move.add(right);
      if (held.has("KeyA")) move.sub(right);
      if (held.has("KeyE")) move.y += 1;
      if (held.has("KeyQ")) move.y -= 1;
      free.pos.addScaledVector(move, free.speed * dt * (held.has("ShiftLeft") ? 4 : 1));
      return true;
    },
    apply() {
      camera.position.copy(free.pos);
      camera.rotation.set(free.pitch, free.yaw, 0, "YXZ");
      camera.fov = free.fov;
    },
  };
}
