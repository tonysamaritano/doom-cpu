// Each finger owns its buttons until lift or cancellation. Merge the masks so
// releasing the stick never clears a shot or turn held by the other thumb.
function touchPad(keys, playing, update, turn) {
  document.body.classList.add("phone");
  const pick = (selector) => document.querySelector(selector);
  const stick = pick("#stick"),
    track = pick("#track"),
    knob = pick("#knob");
  const arms = pick("#arms"),
    weapons = pick("#weapons");
  const touches = new Map();

  function showWeapons(open) {
    weapons.hidden = !open;
    arms.setAttribute("aria-expanded", String(open));
  }
  arms.onclick = () => showWeapons(weapons.hidden);
  for (let i = 1; i <= 7; i++) {
    const button = document.createElement("button");
    button.dataset.key = "Digit" + i;
    button.textContent = i;
    button.setAttribute("aria-label", "Weapon " + i);
    weapons.append(button);
  }

  function move(finger, e) {
    const { button } = finger;
    if (button === stick) {
      const box = track.getBoundingClientRect();
      const radius = box.width / 2;
      const dx = (e.clientX - box.left) / radius - 1;
      const dy = (e.clientY - box.top) / radius - 1;
      const distance = Math.hypot(dx, dy);
      const scale = (radius * 0.63) / Math.max(1, distance);
      knob.style.transform = `translate(${dx * scale}px, ${dy * scale}px)`;
      track.classList.toggle("running", distance > 0.82);
      const threshold = Math.max(0.19, distance * 0.38);
      finger.mask = 0;
      if (Math.abs(dy) > threshold) finger.mask |= 1 << keys[dy < 0 ? "KeyW" : "KeyS"];
      if (Math.abs(dx) > threshold) finger.mask |= 1 << keys[dx < 0 ? "KeyA" : "KeyD"];
      if (distance > 0.82) finger.mask |= 1 << keys.ShiftLeft;
    } else if (button.matches("canvas, .fire")) {
      turn(e.clientX - finger.x);
      finger.x = e.clientX;
    }
    update();
  }

  function lift(id) {
    const finger = touches.get(id);
    if (!finger) return;
    touches.delete(id);
    const { button } = finger;
    button.classList.remove("pressed");
    if (button === stick) {
      knob.style.transform = "";
      track.classList.remove("running");
    }
    if (button.parentElement === weapons) showWeapons(false);
    update();
  }

  for (const button of document.querySelectorAll("#stick, [data-key], canvas")) {
    button.onpointerdown = (e) => {
      if (!playing() || button.classList.contains("pressed")) return;
      e.preventDefault();
      button.setPointerCapture(e.pointerId);
      button.classList.add("pressed");
      const key = button.dataset.key;
      const finger = { button, x: e.clientX, mask: key ? 1 << keys[key] : 0 };
      touches.set(e.pointerId, finger);
      move(finger, e);
    };
    button.onpointermove = (e) => {
      const finger = touches.get(e.pointerId);
      if (finger) move(finger, e);
    };
    button.onpointerup =
      button.onpointercancel =
      button.onlostpointercapture =
        (e) => lift(e.pointerId);
  }
  return {
    held() {
      let mask = 0;
      for (const finger of touches.values()) mask |= finger.mask;
      return mask;
    },
    clear() {
      for (const [id, { button }] of touches) {
        button.classList.remove("pressed");
        if (button.hasPointerCapture(id)) button.releasePointerCapture(id);
      }
      touches.clear();
      knob.style.transform = "";
      track.classList.remove("running");
      showWeapons(false);
    },
  };
}
