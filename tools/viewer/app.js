"use strict";

// The interactive viewer: open a physical bundle (or a DEF and its LEFs), pick
// a mode, inspect cells, pins and nets, and play activity over the layout.
// `#bundle=<url>&activity=<url>&mode=<name>&layered` opens files from the
// serving host without the form, for links and automated checks.

// The illustration is registered to one specific route. Rebuilding the same
// named top can move every cell, so match the complete DEF before using it.
async function loadWaferSurface(design, name) {
  if (
    name !== "risc_doom_core" ||
    !globalThis.crypto?.subtle ||
    typeof rd32iWaferImage === "undefined"
  )
    return null;
  const hex = await sha256Hex(new TextEncoder().encode(design.replace(/\r\n/g, "\n")));
  if (hex !== "045096875bfef0c2ae2576a2ec91ed77f0a4fb231b7e316e31503afc78c54bca") return null;
  const texture = await new THREE.TextureLoader().loadAsync(rd32iWaferImage);
  texture.colorSpace = THREE.SRGBColorSpace;
  return texture;
}

// Read the chosen files: one ZIP bundle, or one DEF plus its LEFs.
async function readLayoutFiles(files) {
  const zips = files.filter((f) => /\.zip$/i.test(f.name));
  if (zips.length) {
    if (files.length !== 1) throw Error("Choose either one bundle ZIP or a DEF with its LEFs.");
    return openBundle(zips[0]);
  }
  const defs = files.filter((f) => /\.def$/i.test(f.name)),
    lefs = files.filter((f) => /\.t?lef$/i.test(f.name));
  if (defs.length !== 1) throw Error("Choose one routed DEF.");
  if (!lefs.length) throw Error("Add the technology and cell LEFs, then open the layout.");
  // Technology LEFs first: they define the routing layers the cell LEFs use.
  lefs.sort((a, b) => Number(/tech/i.test(b.name)) - Number(/tech/i.test(a.name)));
  const [def, ...libraries] = await Promise.all([defs[0], ...lefs].map((f) => f.text()));
  return { def, libraries, names: [defs[0].name, ...lefs.map((f) => f.name)] };
}

// Activity: a film bake (doom-cpu.film-activity.v3) or a compiled 2D clip
// (doom-cpu.activity.v1) whose geometry digests must match the open layout.
async function readActivity(text, files, layout, owners) {
  async function matchGeometry(geometry) {
    const hashes = await Promise.all(
      [files.def, ...files.libraries].map((t) => sha256Hex(new TextEncoder().encode(t))),
    );
    return (
      geometry?.def === hashes[0] &&
      JSON.stringify(geometry.lefs) === JSON.stringify(hashes.slice(1).sort())
    );
  }
  const block = /<script id="project" type="application\/json">([\s\S]*?)<\/script>/.exec(text);
  if (!block) {
    const bake = JSON.parse(text);
    if (
      files.bytes &&
      bake.sources?.bundle &&
      bake.sources.bundle !== (await sha256Hex(files.bytes))
    )
      throw Error("This activity was captured on a different physical bundle.");
    if (!files.bytes && bake.sources?.geometry && !(await matchGeometry(bake.sources.geometry)))
      throw Error("This activity belongs to a different DEF or LEF set.");
    const activity = activityFromBake(bake, layout, owners);
    activity.verifiedGeometry = Boolean(
      files.bytes ? bake.sources?.bundle : bake.sources?.geometry,
    );
    return activity;
  }
  const project = JSON.parse(block[1]);
  if (project.format !== "doom-cpu.activity.v1") throw Error("Unsupported activity clip format.");
  if (!(await matchGeometry(project.geometry)))
    throw Error("This clip belongs to a different DEF or LEF set.");
  return activityFromClip(project, layout, owners);
}

function openLayout(layout, files, surfaceTexture, renderer) {
  const palette = STACK_RENDER_DEFAULTS;
  const viewport = document.getElementById("viewport");
  const model = sceneModel(layout);
  const { stack } = model;
  const tables = ownerTables(model);
  const [x0, y0, x1, y1] = layout.die;
  renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
  viewport.append(renderer.domElement);
  renderer.domElement.setAttribute("aria-hidden", "true");
  const view = orbitCamera(stack.size);
  const loop = frameLoop(draw);
  const el = (id) => document.getElementById(id);

  // ---- Modes ----------------------------------------------------------------
  const scenes = modeScenes(model, tables, {
    renderer,
    surface: surfaceTexture,
    look: palette.look,
    width: 1,
    height: 1,
    bloom: palette.bloom,
    layerFilters: true,
  });
  let signals, stopPower;
  const explode = el("explode"),
    powerProgress = el("powerProgress"),
    ioChoice = el("ioChoice");
  const waveforms = el("waveforms"),
    note = el("modeNote");
  function prepareSignals() {
    if (signals) return;
    signals = signalViews(model, tables);
    for (const pin of signals.io) ioChoice.add(new Option(pin.name, pin.anchor));
    if (signals.io.some((pin) => pin.anchor === "pad:tx")) ioChoice.value = "pad:tx";
    const { ids, labels, colors, counts } = signals.groups;
    ids.forEach((_, index) => {
      if (!counts[index]) return;
      const row = document.createElement("li"),
        swatch = document.createElement("i");
      swatch.className = "swatch";
      swatch.style.setProperty("--swatch", new THREE.Color(...colors[index]).getStyle());
      row.append(swatch, labels[index]);
      el("legend").append(row);
    });
  }
  function runPower() {
    stopPower?.();
    const start = performance.now();
    stopPower = loop.animate((now) => {
      const t = clamp01((now - start) / 6500);
      powerProgress.value = t;
      loop.redraw();
      return t < 1;
    });
  }
  el("replayPower").addEventListener("click", runPower);
  powerProgress.addEventListener("input", () => {
    stopPower?.();
    loop.redraw();
  });
  for (const control of [
    explode,
    ioChoice,
    el("metalLift"),
    el("texel"),
    el("dieScope"),
    el("dieLight"),
  ])
    control.addEventListener("input", () => loop.redraw());
  let modeName = "silicon",
    mode;
  const renderSize = new THREE.Vector2();
  function useMode(name) {
    stopPower?.();
    const previous = mode;
    mode = scenes.get(name);
    if (previous?.silicon.uniforms?.uNeutral) clearStack(tables, previous.silicon.uniforms);
    if (previous && signals) signals.pulses(previous.silicon.scene, "", {});
    modeName = name;
    painter = null;
    applyModeFinish(name, mode.silicon.uniforms);
    if (VIEWER_MODES[name].signals) prepareSignals();
    el("subsystemPanel").hidden = name !== "subsystems";
    el("diePanel").hidden = name !== "die" || !model.package;
    el("texel").parentElement.hidden = !mode.hasTexel;
    el("ioPanel").hidden = name !== "io";
    el("powerPanel").hidden = name !== "power-up";
    waveforms.hidden = !["cycle", "io"].includes(name);
    note.textContent =
      {
        die: "Routed design. Package, wire loops and vertical relief are illustrative.",
        wafer: "Illustrated 300 mm wafer. Zoom into the central die to inspect the routed layout.",
        subsystems: "Colours follow placed instances and the registers their logic feeds.",
        io: "Choose a pad or pin to follow its connections.",
        cycle:
          "Gold marks switching logic. Teal marks a held high level. Pulse motion illustrates routed connectivity.",
      }[name] ?? "";
    view.overview(name === "wafer" ? Math.min(1, stack.size / WAFER_DIAMETER) : 1);
    if (name === "power-up") runPower();
    if (outline.visible) mode.silicon.scene.add(outline);
    for (const button of el("modes").children)
      button.setAttribute("aria-pressed", String(button.dataset.mode === name));
    view.setView(VIEWER_MODES[name].lens === "top", loop, applyView);
    applyView();
  }
  for (const [name, preset] of Object.entries(VIEWER_MODES)) {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = preset.label;
    button.dataset.mode = name;
    button.addEventListener("click", () => useMode(name));
    el("modes").append(button);
  }

  // ---- Layer controls ----------------------------------------------------------
  const layerList = el("layers"),
    spacingInput = el("spacing"),
    exposedLayer = el("exposedLayer");
  const surfaceEnabled = el("surfaceEnabled"),
    labelMode = el("ioLabelMode");
  const toolbar = document.querySelector(".view-toolbar");
  el("surfaceControl").hidden = !surfaceTexture;
  const routed = [
    ...new Set([
      ...model.wires.lines.map((s) => s[7]),
      ...model.wires.vias.flatMap((v) => [v[8], v[8] + 1]),
      ...model.pins.map((p) => p[7]),
    ]),
  ].sort((a, b) => a - b);
  const enabled = new Set(routed);
  const shown = { cells: true, vias: true, pins: true, power: true };
  function layerToggle(label, color, onChange) {
    const line = document.createElement("label");
    line.className = "layer";
    const checkbox = document.createElement("input");
    checkbox.type = "checkbox";
    checkbox.checked = true;
    checkbox.addEventListener("change", () => {
      onChange(checkbox.checked);
      applyView();
    });
    const swatch = document.createElement("span");
    swatch.className = "swatch";
    swatch.style.setProperty("--swatch", "#" + color.toString(16).padStart(6, "0"));
    line.append(checkbox, swatch, label);
    layerList.append(line);
  }
  layerToggle("Standard cells", MICROGRAPH.cell.color, (v) => {
    shown.cells = v;
    if (!v) clearSelection();
  });
  for (const id of routed)
    layerToggle(stack.layers[id].name, stack.layers[id].color, (v) =>
      v ? enabled.add(id) : enabled.delete(id),
    );
  layerToggle("Vias", MICROGRAPH.via.color, (v) => {
    shown.vias = v;
  });
  layerToggle("I/O pins", MICROGRAPH.pin.color, (v) => {
    shown.pins = v;
  });
  layerToggle("Power nets", MICROGRAPH.power.color, (v) => {
    shown.power = v;
  });
  if (routed.some((id) => stack.layers[id].estimated))
    document.querySelector(".aside-note").textContent =
      "Missing LEF heights or thicknesses use estimated dimensions at 1×.";
  exposedLayer.add(new Option("Full stack", ""));
  for (const id of [...routed].reverse().slice(1))
    exposedLayer.add(new Option(stack.layers[id].name, id));
  for (const input of [spacingInput, exposedLayer, surfaceEnabled])
    input.addEventListener("input", applyView);
  exposedLayer.addEventListener("change", applyView);
  labelMode.addEventListener("change", () => loop.redraw());

  let scale = 1;
  function settings() {
    const ceiling = exposedLayer.disabled ? Infinity : Number(exposedLayer.value) || Infinity;
    // The stack look etches everything above the exposed layer.
    const strip = Number.isFinite(ceiling)
      ? layout.layers[ceiling].height + layout.layers[ceiling].thickness + 0.01
      : 1e3;
    const fullStack =
      shown.cells && shown.pins && shown.vias && shown.power && enabled.size === routed.length;
    return {
      scale: Number(spacingInput.value),
      wafer: view.blend,
      layers: enabled,
      ceiling,
      strip,
      showCells: shown.cells,
      kinds: { via: shown.vias, powerVia: shown.vias, pin: shown.pins, power: shown.power },
      surfaceWeight:
        surfaceEnabled.checked && fullStack && selected === -1 && picker.value === "" ? 0.98 : 0,
    };
  }
  function applyView() {
    const top = view.top;
    spacingInput.disabled = exposedLayer.disabled = top;
    scale = mode.view(settings(), view.camera);
    spacingInput.setAttribute("aria-valuetext", scale.toFixed(1) + " times");
    el("spacingValue").textContent = Number(scale.toFixed(1)) + "×";
    el("perspective").setAttribute("aria-pressed", String(!top));
    el("top").setAttribute("aria-pressed", String(top));
    document.querySelector(".help").textContent = top
      ? "Drag to pan · Scroll or pinch to zoom"
      : "Drag to orbit · Shift-drag to pan · Scroll or pinch to zoom";
    loop.redraw();
  }

  // ---- Labels and drawing ----------------------------------------------------------
  const planeOf = (layer) =>
    enabled.has(layer) && shown.pins && layer <= (Number(exposedLayer.value) || Infinity)
      ? stack.slab(layer, scale).centre
      : null;
  const pinLabels = makePinLabels(layout.pins, layout.die, stack.world, planeOf);
  function draw() {
    const w = viewport.clientWidth,
      h = viewport.clientHeight;
    if (!w || !h) return;
    const labels = labelMode.value;
    const framing = { off: 0.55, overview: 0.73, outputs: 0.78, inputs: 0.8, all: 0.86 }[labels];
    view.project(w, h, modeName === "die" && model.package ? Math.max(0.81, framing) : framing);
    renderer.getSize(renderSize);
    if (renderSize.x !== w || renderSize.y !== h) renderer.setSize(w, h, false);
    renderer.getDrawingBufferSize(renderSize);
    mode.resize?.(renderSize.x, renderSize.y);
    mode.view(
      {
        ...settings(),
        explode: +el("metalLift").value,
        texel: Number(el("texel").checked),
        dieLight: +el("dieLight").value,
      },
      view.camera,
    );
    paint();
    if (selected >= 0) outline.position.y = 0.22 + cellLift(selected);
    mode.render(view.camera, { activity, tick: lastTick });
    pinLabels.render(
      renderer,
      view.camera,
      w,
      h,
      mode.isLive && !mode.isLive(view.camera) ? "off" : labels,
      toolbar.offsetTop + toolbar.offsetHeight + 6,
    );
  }

  // ---- Stats -----------------------------------------------------------------------
  const stats = el("stats"),
    number = new Intl.NumberFormat("en-US");
  for (const [label, value] of [
    ["DIE", (x1 - x0).toFixed(2) + " × " + (y1 - y0).toFixed(2) + " µm"],
    ["CELLS", number.format(layout.cells.length)],
    ["SIGNAL & CLOCK NETS", number.format(layout.nets.filter((net) => !net[1]).length)],
  ]) {
    const item = document.createElement("div"),
      name = document.createElement("dt"),
      actual = document.createElement("dd");
    name.textContent = label;
    actual.textContent = value;
    item.append(name, actual);
    stats.append(item);
  }

  // ---- Camera controls ---------------------------------------------------------------
  el("perspective").addEventListener("click", () => view.setView(false, loop, applyView));
  el("top").addEventListener("click", () => view.setView(true, loop, applyView));
  el("reset").addEventListener("click", () => {
    view.reset();
    applyView();
  });
  const zoom = (factor) => {
    view.zoom(factor);
    loop.redraw();
  };
  const pan = (dx, dy) => {
    view.pan(dx, dy, viewport.clientHeight);
    loop.redraw();
  };
  const orbit = (dx, dy) => {
    view.orbit(dx, dy, viewport.clientHeight);
    loop.redraw();
  };

  // ---- Selection -------------------------------------------------------------------
  const picker = el("signalPicker"),
    selection = el("selection");
  const pick = layoutPicker(layout, stack);
  let selected = -1;
  const outline = new THREE.LineSegments(
    new THREE.EdgesGeometry(new THREE.BoxGeometry(1, 1, 1)),
    new THREE.LineBasicMaterial({ color: 0xffefbf, depthTest: false }),
  );
  outline.visible = false;
  outline.renderOrder = 9;
  const cellLift = (cell) =>
    modeName === "subsystems" ? tables.cellAux.image.data[4 * cell + 1] : 0;
  function clearSelection() {
    selected = -1;
    outline.visible = false;
    selection.textContent = "Click a cell or pin label to inspect it";
  }
  function inspect(x, y) {
    clearSelection();
    if (mode.isLive && !mode.isLive(view.camera)) return;
    const bounds = viewport.getBoundingClientRect();
    const pin = pinLabels.at(x - bounds.left, y - bounds.top);
    if (pin) {
      if (modeName === "io") ioChoice.value = "pin:" + pin.name;
      selection.textContent =
        pin.name +
        " · " +
        pin.direction +
        " · " +
        layout.layers[pin.layer].name +
        " · " +
        pin.x.toFixed(2) +
        ", " +
        pin.y.toFixed(2) +
        " µm";
    } else if (shown.cells) {
      const nx = ((x - bounds.left) / bounds.width) * 2 - 1,
        ny = 1 - ((y - bounds.top) / bounds.height) * 2;
      if (modeName === "subsystems") {
        const lifts = new Set();
        for (let i = 0; i < layout.cells.length; ++i) lifts.add(cellLift(i));
        for (const lift of [...lifts].sort((a, b) => b - a)) {
          selected = pick.cell(
            view.camera,
            nx,
            ny,
            mode.pickHeight + lift,
            (i) => cellLift(i) === lift,
          );
          if (selected >= 0) break;
        }
      } else selected = pick.cell(view.camera, nx, ny, mode.pickHeight);
      if (selected >= 0) {
        const [name, master, cx, cy, w, h] = layout.cells[selected];
        if (modeName === "io") {
          const choice = signals.io.find((item) => item.anchor === "pad:" + padName(name));
          if (choice) ioChoice.value = choice.anchor;
        }
        outline.position.set(...stack.world(cx + w / 2, cy + h / 2, 0.22));
        outline.scale.set(w, 0.58, h);
        outline.visible = true;
        mode.silicon.scene.add(outline);
        selection.textContent =
          name + " · " + master + " · " + cx.toFixed(2) + ", " + cy.toFixed(2) + " µm";
      }
    }
    applyView();
  }
  picker.add(new Option("None", ""));
  for (const [index, [name, , segments]] of layout.nets.entries())
    if (segments.length) picker.add(new Option(name, index));
  picker.addEventListener("change", applyView);

  // ---- Pointer and keys ------------------------------------------------------------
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
    const dx = next.x - old.x,
      dy = next.y - old.y;
    if (!gestureMoved && Math.hypot(dx, dy) < 4) return;
    gestureMoved = true;
    pointers.set(event.pointerId, next);
    if (pointers.size >= 2) {
      const other = [...pointers].find(([id]) => id !== event.pointerId)[1];
      zoom(distance(next, other) / Math.max(1, distance(old, other)));
      pan(dx / 2, dy / 2);
    } else if (event.shiftKey || event.buttons === 2) pan(dx, dy);
    else orbit(dx, dy);
  });
  function finishGesture(event) {
    if (!pointers.delete(event.pointerId)) return;
    if (event.type === "pointerup" && !gestureMoved) inspect(event.clientX, event.clientY);
  }
  for (const name of ["pointerup", "pointercancel", "lostpointercapture"])
    viewport.addEventListener(name, finishGesture);
  viewport.addEventListener("contextmenu", (event) => event.preventDefault());
  viewport.addEventListener(
    "wheel",
    (event) => {
      event.preventDefault();
      zoom(Math.exp(-event.deltaY * 0.0013));
    },
    { passive: false },
  );
  viewport.addEventListener("keydown", (event) => {
    const directions = {
      ArrowLeft: [-18, 0],
      ArrowRight: [18, 0],
      ArrowUp: [0, -18],
      ArrowDown: [0, 18],
    };
    if (clip && ["[", "]"].includes(event.key)) {
      event.preventDefault();
      clip.pause();
      const step = event.key === "]" ? 1 : -1;
      const tick = Math.max(
        0,
        Math.min(+slider.max, Math.floor(clip.frame / framesPerTick) + step),
      );
      clip.seek(tick * framesPerTick);
    } else if (event.key in directions) {
      event.preventDefault();
      (event.shiftKey ? pan : orbit)(...directions[event.key]);
    } else if (["+", "=", "-"].includes(event.key)) {
      event.preventDefault();
      zoom(event.key === "-" ? 0.85 : 1.18);
    }
  });

  // ---- Activity --------------------------------------------------------------------
  // A bake plays one frame per trace tick; a clip plays its own shots.
  let activity = null,
    clip = null,
    painter = null,
    framesPerTick = 1;
  const slider = el("activityFrame"),
    play = el("activityPlay"),
    status = el("activityStatus");
  let lastTick = 0;
  function paint() {
    const frame = clip?.frame ?? 0;
    const shotFrame = activity?.timeline && activity.shotAt(frame);
    const tick = shotFrame ? shotFrame.tick : frame / framesPerTick;
    lastTick = tick;
    if (modeName === "die") {
      waveforms.hidden = !el("dieScope").checked || !activity?.source?.readouts?.clk;
      if (!waveforms.hidden) {
        const w = viewport.clientWidth,
          h = viewport.clientHeight;
        if (waveforms.width !== w || waveforms.height !== h) {
          waveforms.width = w;
          waveforms.height = h;
        }
        const context = waveforms.getContext("2d");
        context.clearRect(0, 0, w, h);
        drawDieScope(context, activity, tick);
      }
    }
    const owner = picker.value === "" ? undefined : model.owners.netOwner.get(Number(picker.value));
    const highlight = owner === undefined ? [] : [owner];
    if (VIEWER_MODES[modeName].signals) {
      const options = {
        activity,
        tick,
        scale,
        ceiling: settings().ceiling,
        explode: +explode.value,
        progress: +powerProgress.value,
        io: ioChoice.value,
      };
      const caption = signals.paint(modeName, options);
      signals.pulses(mode.silicon.scene, modeName, options);
      if (caption) note.textContent = caption;
      if (!waveforms.hidden) signals.overlay(waveforms, modeName, activity, tick, options);
    } else if (modeName === "stack" && activity && !shotFrame) {
      painter ??= stackPainter(activity, tables, mode.silicon.uniforms, palette);
      const stage = {
        focus: Array(7).fill(1),
        lift: Array(7).fill(0),
        tint: 0,
        wash: 0,
        surface: 1,
        grid: 1,
      };
      painter.arrange(stage);
      painter.paint(tick, palette.glow.minTau, 1, stage);
    } else {
      const only = shotFrame?.shot.signals.flatMap((name) => activity.signals.get(name));
      paintLogic(tables, activity, tick, { only, highlight, flash: shotFrame ? 0 : 1.5 });
    }
    if (owner !== undefined && mode.silicon.uniforms.uNeutral)
      tables.netGlow.image.data.set([4, 4, 4], 4 * owner);
  }
  function syncControls() {
    const frame = clip?.frame ?? 0;
    if (activity?.timeline) {
      const { shot, tick } = activity.shotAt(frame);
      status.textContent = shot.title + " · tick " + tick;
    } else if (activity) {
      const tick = activity.from + Math.floor(frame / framesPerTick);
      status.textContent = "Trace tick " + tick + " of " + activity.to;
    }
    if (activity?.verifiedGeometry === false) status.textContent += " · layout identity unverified";
    slider.value = Math.floor(frame / framesPerTick);
    play.textContent = clip?.playing ? "Pause" : "Play";
    loop.redraw();
  }
  function attachActivity(next) {
    clip?.pause();
    activity = next;
    // Sampled values change on their recorded ticks. Between samples the
    // presentation can move a pulse along the route at display frame rate.
    framesPerTick = next.timeline ? 1 : 4;
    const last = next.timeline ? next.timeline.count - 1 : next.to - next.from;
    clip = transport(
      loop,
      last * framesPerTick + 1,
      (next.fps ?? 15) * framesPerTick,
      syncControls,
    );
    syncControls();
    painter = null;
    slider.max = last;
    el("activityControls").hidden = false;
    el("activityPanel").open = true;
    loop.redraw();
  }
  slider.addEventListener("input", () => {
    const frame = Number(slider.value);
    clip.pause();
    clip.seek(frame * framesPerTick);
  });
  play.addEventListener("click", () => clip?.toggle());

  useMode(model.package ? "die" : "silicon");
  const observer = new ResizeObserver(() => loop.redraw());
  observer.observe(viewport);
  return {
    attachActivity: async (text) =>
      attachActivity(await readActivity(text, files, layout, model.owners)),
    useMode,
    setView: (top) => view.setView(top, loop, applyView),
    close() {
      observer.disconnect();
      loop.stop();
      signals?.dispose();
      scenes.dispose();
      surfaceTexture?.dispose();
      renderer.dispose();
      renderer.forceContextLoss();
    },
  };
}

// ---- Loading ---------------------------------------------------------------------
const form = document.getElementById("loader");
const message = document.getElementById("message");
const template = document.querySelector("main").cloneNode(true);
let current;

async function open(files, activityText) {
  const layout = parseLayout(files.def, files.libraries, true);
  let texture,
    warning = "";
  try {
    texture = await loadWaferSurface(files.def, layout.name);
  } catch (error) {
    warning = "Illustrated surface unavailable: " + error.message;
  }
  const previous = document.querySelector("main");
  const stats = document.getElementById("stats");
  const previousStats = Array.from(stats.children);
  const next = template.cloneNode(true);
  next.hidden = false;
  previous.replaceWith(next);
  stats.replaceChildren();
  let renderer, opened;
  try {
    renderer = new THREE.WebGLRenderer({ antialias: true });
    opened = openLayout(layout, files, texture, renderer);
  } catch (error) {
    renderer?.dispose();
    renderer?.forceContextLoss();
    texture?.dispose();
    next.replaceWith(previous);
    stats.replaceChildren(...previousStats);
    throw error;
  }
  current?.close();
  current = opened;
  document.querySelector("h1").textContent = layout.name;
  document.title = layout.name + " · Physical layout";
  message.textContent = warning;
  if (activityText) {
    try {
      await current.attachActivity(activityText);
    } catch (error) {
      document.getElementById("activityStatus").textContent = error.message;
    }
  }
  return current;
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  const submit = form.querySelector('button[type="submit"]');
  submit.disabled = true;
  message.textContent = "Reading layout…";
  try {
    const files = await readLayoutFiles(Array.from(document.getElementById("bundleFiles").files));
    const activity = document.getElementById("activityFile").files[0];
    await open(files, await activity?.text());
  } catch (error) {
    message.textContent = error.message;
  } finally {
    submit.disabled = false;
  }
});

// A later activity choice attaches to the open layout.
document.getElementById("activityFile").addEventListener("change", async (event) => {
  const file = event.target.files[0];
  if (!file || !current) return;
  try {
    await current.attachActivity(await file.text());
  } catch (error) {
    document.getElementById("activityStatus").textContent = error.message;
  }
});

// Links: #bundle=<url>[&activity=<url>][&mode=<name>][&layered]
addEventListener("load", async () => {
  const params = new URLSearchParams(location.hash.slice(1));
  if (!params.has("bundle")) return;
  message.textContent = "Reading layout…";
  try {
    const files = await openBundle(
      await fetch(params.get("bundle")).then((r) => {
        if (!r.ok) throw Error("Cannot fetch " + params.get("bundle"));
        return r.arrayBuffer();
      }),
    );
    const activity = params.has("activity")
      ? await fetch(params.get("activity")).then((r) => r.text())
      : undefined;
    const opened = await open(files, activity);
    if (params.has("mode")) opened.useMode(params.get("mode"));
    if (params.has("layered")) opened.setView(false);
    document.body.dataset.viewer = "ready";
  } catch (error) {
    message.textContent = error.message;
    document.body.dataset.viewer = "error: " + error.message;
  }
});
