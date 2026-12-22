"use strict";

// A die film: the stack mode played along a scripted shot. tools/film/build.mjs
// packs the routed layout, its baked activity, the shot and the viewer scripts
// into one page. Every frame is a pure function of its index, so preview and
// export agree exactly.
(async () => {
  const params = new URLSearchParams(location.hash.slice(1));
  const [def, ...lefs] = await unpackEmbedded("film-geometry");
  const bake = await unpackEmbedded("film-activity");
  // `#edit=/tools/film/shots/x.json` reloads the shot from a dev server, so
  // camera and timing changes need only a page refresh.
  const embedded = (id) => JSON.parse(document.getElementById(id).textContent);
  const shot = params.get("edit")
    ? await (await fetch(params.get("edit"), { cache: "no-store" })).json()
    : embedded("film-edit");
  const layout = parseLayout(
    def,
    lefs,
    shot.camera?.some((k) => k.mode || k.anchor || k.io) || undefined,
  );
  const edit = resolveFilmShot(embedded("film-defaults"), shot, bake, layout);
  const model = sceneModel(layout);
  const activity = activityFromBake(bake, layout, model.owners);
  const W = edit.width,
    H = edit.height,
    fps = edit.fps;
  const count = Math.round(edit.duration * fps);

  const renderer = new THREE.WebGLRenderer({ antialias: false });
  renderer.setPixelRatio(1);
  renderer.setSize(W, H, false);
  const tables = ownerTables(model);
  const scenes = modeScenes(model, tables, {
    renderer,
    look: edit.look,
    width: W,
    height: H,
    bloom: edit.bloom,
  });
  const { silicon } = scenes.get("stack");
  let signals, lastScene, lastMode;
  const camera = new THREE.PerspectiveCamera(40, W / H, 0.05, 8000);
  let painter = stackPainter(activity, tables, silicon.uniforms, edit);
  const keys = cameraKeys(edit.camera);
  // A camera key's value at t, defaulting as declared in shot-keys.js.
  const value = (name, t) => keys.scalar(name, t, keyDefault(FILM_KEYS, name));

  const output = document.getElementById("film");
  output.width = W;
  output.height = H;
  const ctx = output.getContext("2d");
  const hud = filmHud(ctx, W, H, {
    edit,
    activity,
    layout,
    stack: model.stack,
    camera,
    lift: silicon.lift,
    stageColor: painter.stageColor,
  });
  const waveformStrip = document.createElement("canvas");
  waveformStrip.width = W;
  waveformStrip.height = H;
  const OTHER = OTHER_STAGE;
  let director = null;
  let last = { t: 0, tick: 0, spacing: 1 };
  const modeAt = (t) => filmModeAt(keys.keys, t);
  // A callout with `emphasis` dims every subsystem but its own for `focus`
  // seconds from its reveal (the whole time it is up by default).
  function emphasisAt(t) {
    let best = null;
    for (const label of edit.labels ?? []) {
      if (!label.emphasis || !label.groups) continue;
      const until = label.from + (label.focus ?? label.to - label.from);
      const ramp = Math.min(0.6, (until - label.from) / 3);
      const amount =
        label.emphasis * Math.min(clamp01((t - label.from) / ramp), clamp01((until - t) / ramp));
      if (amount > (best?.amount ?? 0)) best = { groups: label.groups, amount };
    }
    return best;
  }
  function render(frame) {
    const t = frame / fps;
    const tick = Math.max(0, Math.min(bake.to - bake.from, filmTickAt(edit.time, t)));
    const rate = Math.abs(filmTickAt(edit.time, t + 1 / fps) - tick);
    const tau = Math.max(edit.glow.minTau, edit.glow.rateTau * rate);
    const spacing = value("spacing", t);
    if (director?.on) director.apply();
    else poseCamera(camera, keys, t, model.stack.world);
    // A mode key with `dissolve` (seconds) blends from the previous mode.
    const { name, from, mix } = modeAt(t);
    const stage = {
      focus: value("focus", t),
      lift: value("lift", t),
      tint: value("tint", t),
      wash: value("wash", t),
      surface: value("surface", t),
    };
    const explode = value("explode", t);
    stage.explode = explode;
    if (name === "wafer" || from === "wafer") {
      camera.far = WAFER_DIAMETER * 5;
      fitClipPlanes(camera);
    } else {
      // The die, its lifted stack, stage lifts and exploded subsystems.
      const [x0, y0, x1, y1] = layout.die;
      const carrier = (name === "die" || from === "die") && model.package;
      const margin = carrier ? carrier.margin : 0;
      fitClipPlanes(camera, {
        halfWidth: (x1 - x0) / 2 + margin,
        halfDepth: (y1 - y0) / 2 + margin,
        bottom: carrier ? carrier.bottom : -0.5,
        top:
          Math.max(carrier ? carrier.top : 0, model.stack.liftY(model.stack.top, spacing)) +
          Math.max(0, ...stage.lift) +
          explode * model.stack.size * 0.035 * 16 +
          1,
      });
    }
    silicon.update(camera, spacing, value("gain", t), value("fog", t), value("strip", t));
    stage.grid = keys.scalar("grid", t, stage.focus[OTHER]);
    const options = {
      activity,
      tick,
      scale: spacing,
      explode,
      progress: value("progress", t),
      io: keys.step("io", t, ""),
      live: value("live", t),
      emphasis: emphasisAt(t),
    };
    let phase;
    const passes = from
      ? [
          [from, 1],
          [name, mix],
        ]
      : [[name, 1]];
    for (const [pass, alpha] of passes) {
      const mode = scenes.get(pass);
      // Re-arm the stack painter when the film returns to the stack.
      if (pass === "stack" && lastMode && lastMode !== pass && !from) {
        clearStack(tables, silicon.uniforms);
        painter = stackPainter(activity, tables, silicon.uniforms, edit);
      }
      if (!from) lastMode = pass;
      if (pass === "stack") {
        painter.arrange(stage);
        painter.paint(tick, tau, value("power", t), stage);
      } else if (!VIEWER_MODES[pass].signals) paintLogic(tables, activity, tick, { flash: 1.5 });
      if (lastScene && signals && lastScene !== mode)
        signals.pulses(lastScene.silicon.scene, "", {});
      lastScene = mode;
      if (VIEWER_MODES[pass].signals) {
        applyModeFinish(pass, silicon.uniforms);
        signals ??= signalViews(model, tables);
        const said = signals.paint(pass, options);
        if (pass === name) phase = said;
      }
      if (signals) signals.pulses(mode.silicon.scene, pass, options);
      if (mode.silicon !== silicon)
        mode.view(
          {
            scale: spacing,
            wafer: 1,
            explode,
            texel: value("texel", t),
            dieLight: value("dieLight", t),
          },
          camera,
        );
      const focus =
        pass === "die"
          ? camera.position.distanceTo(
              new THREE.Vector3(...model.stack.world(...keys.spline("look", t).toArray())),
            )
          : 0;
      mode.render(camera, {
        activity,
        tick,
        focus,
        aperture: 2.2 + 6.4 * clamp01((1260 - focus) / 740),
        strength: value("bloom", t),
        fade: value("fade", t),
        haze: value("haze", t),
        seed: frame % 97,
      });
      ctx.globalAlpha = alpha;
      ctx.drawImage(renderer.domElement, 0, 0, W, H);
      ctx.globalAlpha = 1;
    }
    if (from) lastMode = name;
    hud(t, tick, stage);
    if (name === "die") drawDieScope(ctx, activity, tick, value("scope", t));
    if (phase) {
      ctx.save();
      ctx.textAlign = "left";
      ctx.fillStyle = "#ece6d8";
      ctx.font = "500 25px Menlo, monospace";
      ctx.fillText(phase, 56, H - 50);
      ctx.restore();
    }
    if (name === "cycle" || name === "io") {
      const strip = waveformStrip;
      signals.overlay(strip, name, activity, tick, { ...options, width: W, height: H, dpi: 1 });
      ctx.drawImage(strip, 0, 0);
    }
    last = {
      t,
      tick,
      spacing,
      mode: name,
      explode: options.explode,
      progress: options.progress,
      io: options.io,
    };
  }

  // Overlay type must be loaded before the first frame is drawn.
  if (document.fonts?.load)
    await Promise.all(
      ["900 34px Archivo", "400 20px Archivo", "600 20px 'JetBrains Mono'"].map((f) =>
        document.fonts.load(f).catch(() => {}),
      ),
    );
  publishClip({ count, fps, canvas: output, render, silicon, camera });
  if (params.has("export")) return;

  // ---- Director ------------------------------------------------------------
  // Space plays. Arrows step (Shift: one second). Home rewinds. H hides the
  // panel. C and K are the free camera (camera/director.js).
  const panel = document.getElementById("director");
  panel.hidden = false;
  const status = panel.querySelector("output"),
    log = panel.querySelector("textarea");
  director = freeFlight(output, camera, {
    layoutPoint: model.stack.layoutPoint,
    ignore: (e) => e.target === log,
    onKey(key) {
      const entry = {
        t: +last.t.toFixed(2),
        ...key,
        spacing: +last.spacing.toFixed(2),
        mode: last.mode ?? "stack",
      };
      if (last.mode === "subsystems") entry.explode = last.explode;
      if (last.mode === "power-up") entry.progress = last.progress;
      if (last.mode === "io") entry.io = last.io;
      log.value += JSON.stringify(entry) + ",\n";
      navigator.clipboard?.writeText(JSON.stringify(entry)).catch(() => {});
    },
  });
  const { loop, clip } = previewTransport(count, fps, params, {
    ignore: (e) => e.target === log,
    extra: (e) => {
      if (e.code === "KeyH") panel.classList.toggle("collapsed");
    },
  });
  let previous = performance.now();
  loop.animate((now) => {
    director.step(Math.min(0.1, (now - previous) / 1000));
    previous = now;
    render(clip.frame);
    status.textContent =
      `t ${last.t.toFixed(2)} s · tick ${last.tick.toFixed(1)} · frame ${clip.frame}/${count}` +
      (director.on
        ? ` · free camera ${model.stack.layoutPoint(camera.position.toArray()).join(", ")} · speed ${director.speed.toFixed(1)}`
        : "") +
      (clip.playing ? "" : " · paused");
    return true;
  });
})().catch((error) => {
  document.body.dataset.filmError = error.stack || error.message;
  console.error(error);
});
