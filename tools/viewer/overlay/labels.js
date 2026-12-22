"use strict";

// Pin labels: one sprite per top-level pin, placed on screen beside the die
// edge nearest the pin without overlapping other labels, with a leader line.
// `planeOf(layer)` gives the scene height of a layer, or null when hidden.
function makePinLabels(pins, die, world, planeOf) {
  const [x0, y0, x1, y1] = die;
  const scene = new THREE.Scene();
  const height = 22;
  const colors = { INPUT: "#a0dfff", OUTPUT: "#ffd295" };
  const position = new THREE.BufferAttribute(new Float32Array(pins.length * 6), 3);
  const colorsBuffer = new THREE.BufferAttribute(new Float32Array(pins.length * 6), 3);
  position.setUsage(THREE.DynamicDrawUsage);
  colorsBuffer.setUsage(THREE.DynamicDrawUsage);
  const leaderGeometry = new THREE.BufferGeometry()
    .setAttribute("position", position)
    .setAttribute("color", colorsBuffer);
  const leaders = new THREE.LineSegments(
    leaderGeometry,
    new THREE.LineBasicMaterial({
      vertexColors: true,
      transparent: true,
      opacity: 0.76,
      depthTest: false,
      depthWrite: false,
    }),
  );
  leaders.frustumCulled = false;
  scene.add(leaders);

  const labels = pins.map(([name, x, y, layer, direction]) => {
    const out = direction === "OUTPUT";
    const tag = direction === "INOUT" ? "I/O" : out ? "OUT" : "IN";
    const color = colors[direction] || "#c6bedf";
    const canvas = document.createElement("canvas");
    const ctx = canvas.getContext("2d");
    const font = '600 11px ui-monospace, "SF Mono", monospace';
    ctx.font = font;
    const width = Math.ceil(ctx.measureText(name).width) + 41;
    canvas.width = width * 2;
    canvas.height = height * 2;
    ctx.scale(2, 2);
    ctx.fillStyle = "#0d1723";
    ctx.strokeStyle = color;
    ctx.beginPath();
    ctx.roundRect(0.5, 0.5, width - 1, height - 1, 4);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = out ? "#463522" : "#1b3548";
    ctx.fillRect(4, 4, 24, 14);
    ctx.textBaseline = "middle";
    ctx.textAlign = "center";
    ctx.font = '700 9px ui-monospace, "SF Mono", monospace';
    ctx.fillStyle = color;
    ctx.fillText(tag, 16, 11.5);
    ctx.textAlign = "left";
    ctx.font = font;
    ctx.fillStyle = "#f1f5fa";
    ctx.fillText(name, 33, 11.5);
    const texture = new THREE.CanvasTexture(canvas);
    texture.colorSpace = THREE.SRGBColorSpace;
    const sprite = new THREE.Sprite(
      new THREE.SpriteMaterial({
        map: texture,
        depthTest: false,
        depthWrite: false,
        toneMapped: false,
      }),
    );
    sprite.renderOrder = 1;
    sprite.visible = false;
    scene.add(sprite);

    const nearest = [
      [x - x0, -1, 0],
      [x1 - x, 1, 0],
      [y - y0, 0, 1],
      [y1 - y, 0, -1],
    ].reduce((a, b) => (a[0] < b[0] ? a : b));
    return {
      name,
      x,
      y,
      layer,
      direction,
      out,
      width,
      sprite,
      normal: nearest.slice(1),
      color: new THREE.Color(color),
    };
  });
  const order = new Intl.Collator("en", { numeric: true });
  labels.sort(
    (a, b) =>
      Number(b.out) - Number(a.out) ||
      Number(a.name.includes("[")) - Number(b.name.includes("[")) ||
      order.compare(a.name, b.name),
  );

  const occupied = [];
  const lanes = [0, 24, 48, 75, 108, 145, 185, 226];
  const offsets = [0, -15, 15, -30, 30, -48, 48, -70, 70, -96, 96, -124, 124, -156, 156, -192, 192];
  let lastView = "";

  function arrange(camera, w, h, mode, toolbarBottom) {
    camera.updateMatrixWorld();
    const view = [
      mode,
      w,
      h,
      toolbarBottom,
      ...camera.matrixWorld.elements,
      ...camera.projectionMatrix.elements,
      ...labels.map(({ layer }) => planeOf(layer) ?? "-"),
    ].join(",");
    if (view === lastView) return;
    lastView = view;
    occupied.length = 0;
    let vertices = 0;
    const anchor = new THREE.Vector3();
    const tip = new THREE.Vector3();
    for (const label of labels) {
      const { x, y, layer, out, width, sprite, normal, color } = label;
      sprite.visible = false;
      const layerPlane = planeOf(layer);
      if (mode === "overview" && (occupied.length >= 8 || /\[(?!0\])\d+\]/.test(label.name)))
        continue;
      if (
        mode === "off" ||
        layerPlane === null ||
        (mode === "outputs" && !out) ||
        (mode === "inputs" && label.direction !== "INPUT")
      )
        continue;
      const plane = layerPlane + 0.4;
      anchor.set(...world(x, y, plane)).project(camera);
      const px = ((anchor.x + 1) * w) / 2;
      const py = ((1 - anchor.y) * h) / 2;
      if (anchor.z < -1 || anchor.z > 1 || px < 0 || px > w || py < 0 || py > h) continue;
      tip
        .set(...world(x, y, plane))
        .add(new THREE.Vector3(normal[0], 0, normal[1]))
        .project(camera);
      const dx = (tip.x - anchor.x) * w;
      const dy = (anchor.y - tip.y) * h;
      const magnitude = Math.hypot(dx, dy);
      // A die side is almost edge-on in some views. Keep that label on screen.
      const alongX = magnitude > 0.0001 ? dx / magnitude : 0;
      const alongY = magnitude > 0.0001 ? dy / magnitude : -1;
      const halfW = width / 2;
      const halfH = height / 2;
      const gap = Math.abs(alongX) * halfW + Math.abs(alongY) * halfH + 13;
      let placed;
      for (const lane of lanes) {
        for (const shift of offsets) {
          const cx = px + alongX * (gap + lane) - alongY * shift;
          const cy = py + alongY * (gap + lane) + alongX * shift;
          const rect = { x0: cx - halfW, x1: cx + halfW, y0: cy - halfH, y1: cy + halfH };
          if (rect.x0 < 8 || rect.x1 > w - 8 || rect.y0 < toolbarBottom || rect.y1 > h - 62)
            continue;
          if (
            occupied.some(
              (other) =>
                rect.x0 < other.x1 + 4 &&
                rect.x1 > other.x0 - 4 &&
                rect.y0 < other.y1 + 4 &&
                rect.y1 > other.y0 - 4,
            )
          )
            continue;
          placed = { ...rect, cx, cy, label };
          break;
        }
        if (placed) break;
      }
      if (!placed) continue;
      occupied.push(placed);
      sprite.position
        .set((2 * placed.cx) / w - 1, 1 - (2 * placed.cy) / h, anchor.z)
        .unproject(camera);
      tip.set((2 * placed.cx) / w - 1, 1 - (2 * (placed.cy + 1)) / h, anchor.z).unproject(camera);
      const worldPerPixel = tip.distanceTo(sprite.position);
      sprite.scale.set(width * worldPerPixel, height * worldPerPixel, 1);
      sprite.visible = true;
      const endX = THREE.MathUtils.clamp(px, placed.x0, placed.x1);
      const endY = THREE.MathUtils.clamp(py, placed.y0, placed.y1);
      tip.set((2 * endX) / w - 1, 1 - (2 * endY) / h, anchor.z).unproject(camera);
      position.setXYZ(vertices, ...world(x, y, plane));
      position.setXYZ(vertices + 1, tip.x, tip.y, tip.z);
      colorsBuffer.setXYZ(vertices, color.r, color.g, color.b);
      colorsBuffer.setXYZ(vertices + 1, color.r, color.g, color.b);
      vertices += 2;
    }
    leaderGeometry.setDrawRange(0, vertices);
    position.needsUpdate = true;
    colorsBuffer.needsUpdate = true;
  }

  return {
    render(renderer, camera, w, h, mode, toolbarBottom) {
      arrange(camera, w, h, mode, toolbarBottom);
      if (!occupied.length) return;
      const clear = renderer.autoClear;
      renderer.autoClear = false;
      renderer.render(scene, camera);
      renderer.autoClear = clear;
    },
    at(x, y) {
      return occupied.find((rect) => x >= rect.x0 && x <= rect.x1 && y >= rect.y0 && y <= rect.y1)
        ?.label;
    },
  };
}
