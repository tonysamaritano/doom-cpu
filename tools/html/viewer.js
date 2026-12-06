"use strict";

function openLayout(layout, sourceFiles) {
  const viewport = document.getElementById("viewport");
  const [x0, y0, x1, y1] = layout.die;
  const width = x1 - x0;
  const depth = y1 - y0;
  const size = Math.max(width, depth);
  const centerX = (x0 + x1) / 2;
  const centerY = (y0 + y1) / 2;
  const renderer = new THREE.WebGLRenderer({ antialias: true });
  renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
  viewport.append(renderer.domElement);
  renderer.domElement.setAttribute("aria-hidden", "true");

  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x0a1118);
  const camera = new THREE.Camera();
  const cameraDistance = size * 1.25;
  const near = 0.1;
  const far = size * 12;
  const perspectiveProjection = new THREE.Matrix4();
  let zoomLevel = 1;
  let viewHeight = size;
  const target = new THREE.Vector3();
  const geometry = new THREE.BoxGeometry(1, 1, 1);
  const stamp = new THREE.Object3D();
  const palette = [0xe7a16e, 0x7fe3cf, 0xf1c77b, 0x9eacff, 0xf492b0, 0x78bdf2, 0xc7a7ff];
  const pinColor = 0xfdf2c5;
  const viaColor = 0x8193ad;
  const cellColor = 0xc28267;
  const stack = new Map();
  const div = document.getElementById("layers");
  const spacingInput = document.getElementById("spacing");
  const wafer = { value: 1 };
  let spacing = Number(spacingInput.value);
  const renderSize = new THREE.Vector2();
  const pinLabels = makePinLabels(layout.pins, layout.die, (layer) => stack.get(layer));
  const labelMode = document.getElementById("ioLabelMode");
  const toolbar = document.querySelector(".view-toolbar");
  labelMode.addEventListener("change", draw);

  function draw() {
    const w = viewport.clientWidth;
    const h = viewport.clientHeight;
    if (!w || !h) return;
    const aspect = w / h;
    const labels = showPins ? labelMode.value : "off";
    const framing = { off: 0.63, overview: 0.73, outputs: 0.78, inputs: 0.80, all: 0.86 }[labels];
    const halfHeight = size * framing / (Math.min(aspect, 1) * zoomLevel);
    viewHeight = 2 * halfHeight;
    const halfWidth = halfHeight * aspect;
    const projection = camera.projectionMatrix;
    projection.makeOrthographic(-halfWidth, halfWidth, halfHeight, -halfHeight, near, far);
    // Both lenses frame the same area at the target plane. Normalize the
    // perspective matrix there before blending to keep that framing stable.
    const nearScale = near / cameraDistance;
    perspectiveProjection.makePerspective(
      -halfWidth * nearScale, halfWidth * nearScale, halfHeight * nearScale, -halfHeight * nearScale, near, far
    ).multiplyScalar(1 / cameraDistance);
    for (let index = 0; index < projection.elements.length; index++) {
      projection.elements[index] = THREE.MathUtils.lerp(
        perspectiveProjection.elements[index], projection.elements[index], wafer.value
      );
    }
    camera.projectionMatrixInverse.copy(projection).invert();
    renderer.getSize(renderSize);
    if (renderSize.x !== w || renderSize.y !== h) renderer.setSize(w, h, false);
    renderer.render(scene, camera);
    pinLabels.render(renderer, camera, w, h, labels, toolbar.offsetTop + toolbar.offsetHeight + 6);
  }

  function layerToggle(label, color, visible, onChange) {
    const line = document.createElement("label");
    line.className = "layer";
    const checkbox = document.createElement("input");
    checkbox.type = "checkbox";
    checkbox.checked = visible;
    checkbox.addEventListener("change", () => {
      onChange(checkbox.checked);
      draw();
    });
    const swatch = document.createElement("span");
    swatch.className = "swatch";
    swatch.style.setProperty("--swatch", "#" + color.toString(16).padStart(6, "0"));
    line.append(checkbox, swatch, label);
    div.append(line);
  }

  function instances(specs, color) {
    const mesh = new THREE.InstancedMesh(geometry, new THREE.MeshBasicMaterial({ color }), specs.length);
    specs.forEach(([x, y, z, w, h, d, tint], i) => {
      stamp.position.set(x - centerX, z, centerY - y);
      stamp.scale.set(w, h, d);
      stamp.updateMatrix();
      mesh.setMatrixAt(i, stamp.matrix);
      if (tint !== undefined) mesh.setColorAt(i, new THREE.Color(tint));
    });
    return mesh;
  }

  const die = instances([[centerX, centerY, -0.9, width, 1.3, depth]], 0x253443);
  siliconFinish(die.material, wafer);
  scene.add(die);
  const outlinePoints = [[x0, y0], [x1, y0], [x1, y1], [x0, y1]].map(
    ([x, y]) => new THREE.Vector3(x - centerX, -0.23, centerY - y)
  );
  scene.add(new THREE.LineLoop(
    new THREE.BufferGeometry().setFromPoints(outlinePoints),
    new THREE.LineBasicMaterial({ color: 0x778795 })
  ));

  const cells = instances(layout.cells.map(([, master, x, y, w, h]) => {
    const filler = master.startsWith("FILLCELL");
    return [x + w / 2, y + h / 2, 0, Math.max(w * 0.9, w - 0.07), filler ? 0.20 : 0.48, Math.max(h * 0.9, h - 0.09),
      filler ? 0x465568 : cellColor];
  }), 0xffffff);
  scene.add(cells);
  const selected = new THREE.LineSegments(
    new THREE.EdgesGeometry(geometry),
    new THREE.LineBasicMaterial({ color: 0xffefbf, depthTest: false })
  );
  selected.visible = false;
  selected.renderOrder = 9;
  scene.add(selected);
  layerToggle("Standard cells", cellColor, true, (visible) => {
    cells.visible = visible;
    if (!visible) clearSelection();
  });

  const routingLayers = new Set();
  for (const [, , segments, vias] of layout.nets) {
    for (const [metal] of segments) routingLayers.add(metal);
    for (const [metal] of vias) {
      routingLayers.add(metal);
      routingLayers.add(metal + 1);
    }
  }
  for (const [,, , metal] of layout.pins) routingLayers.add(metal);

  const powerMeshes = [];
  const pinMeshes = [];

  let showPins = true;
  const viaMeshes = [];
  let showVias = true;
  let showPower = false;
  for (const metal of [...routingLayers].sort((a, b) => a - b)) {
    const signalSpecs = [];
    const powerSpecs = [];
    const signalVias = [];
    const powerVias = [];
    for (const [, power, segments, vias] of layout.nets) {
      for (const [layer, xa, ya, xb, yb, traceWidth] of segments) {
        if (layer !== metal) continue;
        const spec = [(xa + xb) / 2, (ya + yb) / 2, 0,
          Math.abs(xa - xb) + traceWidth, 0.13, Math.abs(ya - yb) + traceWidth];
        (power ? powerSpecs : signalSpecs).push(spec);
      }
      for (const [layer, x, y] of vias) {
        if (layer === metal) (power ? powerVias : signalVias).push([x, y, 0.5, 0.12, 1, 0.12]);
      }
    }
    const group = new THREE.Group();
    scene.add(group);
    const color = palette[(metal - 1) % palette.length];
    const wires = instances(signalSpecs, color);
    group.add(wires);

    const power = instances(powerSpecs, 0x94b4e5);
    group.add(power);
    powerMeshes.push(power);

    const pins = instances(layout.pins.filter((pin) => pin[3] === metal)
      .map(([, x, y]) => [x, y, 0, 0.45, 0.25, 0.45]), pinColor);
    group.add(pins);
    pinMeshes.push(pins);

    for (const [specs, powerOnly] of [[signalVias, false], [powerVias, true]]) {
      const via = instances(specs, viaColor);
      group.add(via);
      viaMeshes.push({ via, metal, powerOnly });
    }

    stack.set(metal, group);
    layerToggle(layout.layers[metal].name, color, true, (value) => {
      group.visible = value;
      updateVias();
    });
  }

  function updateVias() {
    for (const { via, metal, powerOnly } of viaMeshes) {
      via.visible = showVias && stack.get(metal + 1)?.visible && (!powerOnly || showPower);
    }
  }

  function updateSpacing() {
    spacing = THREE.MathUtils.lerp(Number(spacingInput.value), 0.18, wafer.value);
    document.getElementById("spacingValue").textContent = spacing.toFixed(1) + " µm";
    for (const [metal, group] of stack) group.position.y = 0.46 + (metal - 1) * spacing;
    for (const { via } of viaMeshes) via.scale.y = spacing;
  }

  layerToggle("Vias", viaColor, true, (value) => { showVias = value; updateVias(); });
  layerToggle("I/O pins", pinColor, true, (value) => {
    showPins = value;
    for (const mesh of pinMeshes) mesh.visible = value;
  });
  layerToggle("Power nets", 0x94b4e5, false, (value) => {
    showPower = value;
    for (const mesh of powerMeshes) mesh.visible = value;
    updateVias();
  });
  for (const mesh of powerMeshes) mesh.visible = false;
  updateVias();
  updateSpacing();
  spacingInput.addEventListener("input", () => { updateSpacing(); draw(); });

  const stats = document.getElementById("stats");
  const shown = new Intl.NumberFormat("en-US");
  for (const [label, value] of [
    ["DIE", width.toFixed(2) + " × " + depth.toFixed(2) + " µm"],
    ["CELLS", shown.format(layout.cells.length)],
    ["SIGNAL & CLOCK NETS", shown.format(layout.nets.filter((net) => !net[1]).length)]
  ]) {
    const item = document.createElement("div");
    const name = document.createElement("dt");
    const actual = document.createElement("dd");
    name.textContent = label;
    actual.textContent = value;
    item.append(name, actual);
    stats.append(item);
  }

  let theta = 0;
  let phi = 0;
  let waferMode = true;
  let viewFrame = 0;
  let layeredTheta = -0.33;
  let layeredPhi = 0.70;
  spacingInput.disabled = true;
  const perspective = document.getElementById("perspective");
  const top = document.getElementById("top");
  function updateCamera() {
    const offset = new THREE.Vector3().setFromSphericalCoords(cameraDistance, Math.max(0.0001, phi), theta);
    camera.position.copy(target).add(offset);
    camera.lookAt(target);
    perspective.setAttribute("aria-pressed", String(!waferMode));
    top.setAttribute("aria-pressed", String(waferMode));
    draw();
  }

  function zoom(factor) {
    zoomLevel = THREE.MathUtils.clamp(zoomLevel * factor, 0.55, 18);
    draw();
  }

  function orbit(dx, dy) {
    if (viewFrame) return;
    if (waferMode) { pan(dx, dy); return; }
    theta -= dx * 0.009;
    phi = THREE.MathUtils.clamp(phi - dy * 0.009, 0.06, 1.48);
    updateCamera();
  }

  function pan(dx, dy) {
    const scale = viewHeight / Math.max(1, viewport.clientHeight);
    const right = new THREE.Vector3().setFromMatrixColumn(camera.matrixWorld, 0);
    const up = new THREE.Vector3().setFromMatrixColumn(camera.matrixWorld, 1);
    target.addScaledVector(right, -dx * scale).addScaledVector(up, dy * scale);
    updateCamera();
  }

  function setView(toWafer) {
    if (toWafer === waferMode) return;
    if (toWafer && !viewFrame) {
      layeredTheta = theta;
      layeredPhi = phi;
    }
    cancelAnimationFrame(viewFrame);
    waferMode = toWafer;
    document.querySelector(".help").textContent = toWafer ? "Drag to pan · Scroll or pinch to zoom" :
      "Drag to orbit · Shift-drag to pan · Scroll or pinch to zoom";
    spacingInput.disabled = toWafer;
    const from = { theta, phi, blend: wafer.value };
    const angle = (toWafer ? 0 : layeredTheta) - theta;
    const turn = Math.atan2(Math.sin(angle), Math.cos(angle));
    const start = performance.now();
    const duration = matchMedia("(prefers-reduced-motion: reduce)").matches ? 0 : 850;
    function animate(now) {
      const t = duration ? THREE.MathUtils.clamp((now - start) / duration, 0, 1) : 1;
      const eased = t * t * (3 - 2 * t);
      theta = from.theta + turn * eased;
      phi = THREE.MathUtils.lerp(from.phi, toWafer ? 0 : layeredPhi, eased);
      wafer.value = THREE.MathUtils.lerp(from.blend, Number(toWafer), eased);
      updateSpacing();
      updateCamera();
      viewFrame = t < 1 ? requestAnimationFrame(animate) : 0;
    }
    animate(start);
  }
  perspective.addEventListener("click", () => setView(false));
  top.addEventListener("click", () => setView(true));
  document.getElementById("reset").addEventListener("click", () => {
    cancelAnimationFrame(viewFrame);
    viewFrame = 0;
    zoomLevel = 1;
    target.set(0, 0, 0);
    layeredTheta = -0.33;
    layeredPhi = 0.70;
    theta = waferMode ? 0 : layeredTheta;
    phi = waferMode ? 0 : layeredPhi;
    wafer.value = Number(waferMode);
    updateSpacing();
    updateCamera();
  });

  const ray = new THREE.Raycaster();
  const selection = document.getElementById("selection");
  function clearSelection() {
    selected.visible = false;
    selection.textContent = "Click a cell or pin label to inspect it";
  }
  function inspect(x, y) {
    clearSelection();
    const bounds = viewport.getBoundingClientRect();
    const pin = pinLabels.at(x - bounds.left, y - bounds.top);
    if (pin) {
      selection.textContent = pin.name + " · " + pin.direction +
        " · " + layout.layers[pin.layer].name + " · " + pin.x.toFixed(2) + ", " + pin.y.toFixed(2) + " µm";
    } else if (cells.visible) {
      const nx = (x - bounds.left) / bounds.width * 2 - 1;
      const ny = 1 - (y - bounds.top) / bounds.height * 2;
      // A ray through the two clip planes works for both lenses and their blend.
      const start = new THREE.Vector3(nx, ny, -1).unproject(camera);
      const end = new THREE.Vector3(nx, ny, 1).unproject(camera);
      ray.set(start, end.sub(start).normalize());
      const hit = ray.intersectObject(cells, false)[0];
      if (hit) {
        const [name, master, cx, cy, w, h] = layout.cells[hit.instanceId];
        selected.position.set(cx + w / 2 - centerX, 0.22, centerY - (cy + h / 2));
        selected.scale.set(w, 0.58, h);
        selected.visible = true;
        selection.textContent = name + " · " + master + " · " + cx.toFixed(2) + ", " + cy.toFixed(2) + " µm";
      }
    }
    draw();
  }

  const pointers = new Map();
  let gestureMoved = false;
  const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);
  viewport.addEventListener("pointerdown", (event) => {
    if (event.button !== 0 && event.button !== 2) return;
    viewport.setPointerCapture(event.pointerId);
    if (pointers.size === 0) gestureMoved = false;
    if (pointers.size > 0 || event.button === 2 || event.shiftKey) gestureMoved = true;
    pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });
  });
  viewport.addEventListener("pointermove", (event) => {
    const old = pointers.get(event.pointerId);
    if (!old) return;
    const next = { x: event.clientX, y: event.clientY };
    const dx = next.x - old.x;
    const dy = next.y - old.y;
    if (!gestureMoved && Math.hypot(dx, dy) < 4) return;
    gestureMoved = true;
    pointers.set(event.pointerId, next);
    if (pointers.size >= 2) {
      const other = [...pointers].find(([id]) => id !== event.pointerId)[1];
      zoom(distance(next, other) / Math.max(1, distance(old, other)));
      pan(dx / 2, dy / 2);
    } else if (event.shiftKey || event.buttons === 2) {
      pan(dx, dy);
    } else {
      orbit(dx, dy);
    }
  });
  function finishGesture(event) {
    if (!pointers.delete(event.pointerId)) return;
    if (event.type === "pointerup" && !gestureMoved) inspect(event.clientX, event.clientY);
  }
  for (const name of ["pointerup", "pointercancel", "lostpointercapture"]) {
    viewport.addEventListener(name, finishGesture);
  }
  viewport.addEventListener("contextmenu", (event) => event.preventDefault());
  viewport.addEventListener("wheel", (event) => {
    event.preventDefault();
    zoom(Math.exp(-event.deltaY * 0.0013));
  }, { passive: false });
  viewport.addEventListener("keydown", (event) => {
    const directions = { ArrowLeft: [-18, 0], ArrowRight: [18, 0], ArrowUp: [0, -18], ArrowDown: [0, 18] };
    if (event.key in directions) {
      event.preventDefault();
      (event.shiftKey ? pan : orbit)(...directions[event.key]);
    } else if (["+", "=", "-"].includes(event.key)) {
      event.preventDefault();
      zoom(event.key === "-" ? 0.85 : 1.18);
    }
  });
  const picker = document.getElementById("signalPicker");
  picker.add(new Option("None", ""));
  const highlights = [];
  for (const [index, [name, , segments]] of layout.nets.entries()) {
    if (segments.length) picker.add(new Option(name, index));
  }
  picker.addEventListener("change", () => {
    for (const mesh of highlights.splice(0)) {
      mesh.removeFromParent();
      mesh.material.dispose();
      mesh.dispose();
    }
    if (picker.value !== "") {
      const segments = layout.nets[Number(picker.value)][2];
      for (const [layer, group] of stack) {
        const boxes = segments.filter(segment => segment[0] === layer).map(([, ax, ay, bx, by, w]) =>
          [(ax + bx) / 2, (ay + by) / 2, 0.08, Math.abs(ax - bx) + w, 0.17, Math.abs(ay - by) + w]);
        if (!boxes.length) continue;
        const mesh = instances(boxes, 0xffffff);
        group.add(mesh);
        highlights.push(mesh);
      }
    }
    draw();
  });

  const closeActivity = attachActivity(layout, sourceFiles, stack, instances, draw);
  updateCamera();
  const observer = new ResizeObserver(draw);
  observer.observe(viewport);
  return () => {
    closeActivity();
    observer.disconnect();
    cancelAnimationFrame(viewFrame);
    renderer.dispose();
    renderer.forceContextLoss();
  };
}

const form = document.getElementById("loader");
const message = document.getElementById("message");
const template = document.querySelector("main").cloneNode(true);
const selectedLibraries = new Map();
const libraryInput = document.getElementById("lefFiles");
const libraryList = document.getElementById("libraries");

function showLibraries() {
  libraryList.replaceChildren();
  for (const name of selectedLibraries.keys()) {
    const item = document.createElement("li");
    const remove = document.createElement("button");
    remove.type = "button";
    remove.textContent = "Remove";
    remove.setAttribute("aria-label", "Remove " + name);
    remove.addEventListener("click", () => {
      selectedLibraries.delete(name);
      showLibraries();
      message.textContent = "";
    });
    item.append(name, " ", remove);
    libraryList.append(item);
  }
}

libraryInput.addEventListener("change", () => {
  for (const file of libraryInput.files) selectedLibraries.set(file.name, file);
  libraryInput.value = "";
  showLibraries();
  message.textContent = "";
});

let closeLayout;
form.addEventListener("submit", async event => {
  event.preventDefault();
  const submit = form.querySelector('button[type="submit"]');
  submit.disabled = true;
  message.textContent = "Reading layout…";
  try {
    const def = document.getElementById("defFile").files[0];
    const lefs = Array.from(selectedLibraries.values());
    if (!lefs.length) throw Error("Add the technology and cell LEFs, then open the layout.");
    const [design, ...libraries] = await Promise.all([def, ...lefs].map(file => file.text()));
    const layout = parseLayout(design, libraries);
    if (closeLayout) closeLayout();
    const next = template.cloneNode(true);
    document.querySelector("main").replaceWith(next);
    next.hidden = false;
    document.getElementById("stats").replaceChildren();
    closeLayout = openLayout(layout, [def, ...lefs]);
    document.querySelector("h1").textContent = layout.name;
    document.title = layout.name + " · Physical layout";
    message.textContent = "";
  } catch (error) {
    message.textContent = error.message;
  } finally {
    submit.disabled = false;
  }
});
