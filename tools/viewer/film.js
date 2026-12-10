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
  const embedded = id => JSON.parse(document.getElementById(id).textContent);
  const shot = params.get("edit") ? await (await fetch(params.get("edit"), { cache: "no-store" })).json()
    : embedded("film-edit");
  const layout = parseLayout(def, lefs, shot.camera?.some(k => k.mode || k.anchor || k.io) || undefined);
  const edit = resolveFilmShot(embedded("film-defaults"), shot, bake, layout);
  const model = sceneModel(layout);
  const activity = activityFromBake(bake, layout, model.owners);
  const W = edit.width, H = edit.height, fps = edit.fps;
  const count = Math.round(edit.duration * fps);

  const renderer = new THREE.WebGLRenderer({ antialias: false });
  renderer.setPixelRatio(1);
  renderer.setSize(W, H, false);
  const tables = ownerTables(model);
  const scenes = modeScenes(model, tables, { renderer, look: edit.look, width: W, height: H,
    bloom: edit.bloom });
  const { silicon } = scenes.get("stack");
  let signals, lastScene, lastMode;
  const camera = new THREE.PerspectiveCamera(40, W / H, 0.05, 8000);
  let painter = stackPainter(activity, tables, silicon.uniforms, edit);
  const keys = cameraKeys(edit.camera);

  const output = document.getElementById("film");
  output.width = W;
  output.height = H;
  const ctx = output.getContext("2d");
  const hud = filmHud(ctx, W, H, { edit, activity, layout, stack: model.stack, camera, lift: silicon.lift,
    stageColor: painter.stageColor });
  const waveformStrip = document.createElement("canvas");
  waveformStrip.width = W;
  waveformStrip.height = H;
  const OTHER = OTHER_STAGE;
  let director = null;
  let last = { t: 0, tick: 0, spacing: 1 };
  function render(frame) {
    const t = frame / fps;
    const tick = Math.max(0, Math.min(bake.to - bake.from, filmTickAt(edit.time, t)));
    const rate = Math.abs(filmTickAt(edit.time, t + 1 / fps) - tick);
    const tau = Math.max(edit.glow.minTau, edit.glow.rateTau * rate);
    const spacing = keys.scalar("spacing", t, 1);
    if (director?.on) director.apply();
    else poseCamera(camera, keys, t, model.stack.world);
    const name = keys.step("mode", t, "stack");
    const mode = scenes.get(name);
    if (name === "stack" && lastMode && lastMode !== name) {
      clearStack(tables, silicon.uniforms);
      painter = stackPainter(activity, tables, silicon.uniforms, edit);
    }
    lastMode = name;
    const stage = { focus: keys.vector("focus", t, [1, 1, 1, 1, 1, 1, 1]), lift: keys.vector("lift", t, [0, 0, 0, 0, 0, 0, 0]),
      tint: keys.scalar("tint", t, 0), wash: keys.scalar("wash", t, 0), surface: keys.scalar("surface", t, 1) };
    const explode = keys.scalar("explode", t, 0);
    if (name === "wafer") {
      camera.far = WAFER_DIAMETER * 5;
      fitClipPlanes(camera);
    } else {
      // The die, its lifted stack, stage lifts and exploded subsystems.
      const [x0, y0, x1, y1] = layout.die;
      fitClipPlanes(camera, { halfWidth: (x1 - x0) / 2, halfDepth: (y1 - y0) / 2,
        top: model.stack.liftY(model.stack.top, spacing) + Math.max(0, ...stage.lift) +
          explode * model.stack.size * 0.035 * 16 + 1 });
    }
    silicon.update(camera, spacing, keys.scalar("gain", t, undefined), keys.scalar("fog", t, undefined),
      keys.scalar("strip", t, 1e3));
    stage.grid = keys.scalar("grid", t, stage.focus[OTHER]);
    if (name === "stack") {
      painter.arrange(stage);
      painter.paint(tick, tau, keys.scalar("power", t, 1), stage);
    } else if (!VIEWER_MODES[name].signals) paintLogic(tables, activity, tick, { flash: 1.5 });
    if (lastScene && signals && lastScene !== mode) signals.pulses(lastScene.silicon.scene, "", {});
    lastScene = mode;
    const options = { activity, tick, scale: spacing, explode,
      progress: keys.scalar("progress", t, 0), io: keys.step("io", t, "") };
    let phase;
    if (VIEWER_MODES[name].signals) {
      painter.arrange(stage);
      signals ??= signalViews(model, tables);
      phase = signals.paint(name, options);
    }
    if (signals) signals.pulses(mode.silicon.scene, name, options);
    if (mode.silicon !== silicon) mode.view({ scale: spacing, wafer: 1 }, camera);
    mode.render(camera, { strength: keys.scalar("bloom", t, 1), fade: keys.scalar("fade", t, 1),
      haze: keys.scalar("haze", t, 1), seed: frame % 97 });
    ctx.drawImage(renderer.domElement, 0, 0, W, H);
    hud(t, tick, stage);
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
    last = { t, tick, spacing, mode: name, explode: options.explode, progress: options.progress, io: options.io };
  }

  publishClip({ count, fps, canvas: output, render, silicon, camera });
  if (params.has("export")) return;

  // ---- Director ------------------------------------------------------------
  // Space plays. Arrows step (Shift: one second). Home rewinds. H hides the
  // panel. C and K are the free camera (camera/director.js).
  const panel = document.getElementById("director");
  panel.hidden = false;
  const status = panel.querySelector("output"), log = panel.querySelector("textarea");
  director = freeFlight(output, camera, {
    layoutPoint: model.stack.layoutPoint, ignore: e => e.target === log,
    onKey(key) {
      const entry = { t: +last.t.toFixed(2), ...key, spacing: +last.spacing.toFixed(2), mode: last.mode ?? "stack" };
      if (last.mode === "subsystems") entry.explode = last.explode;
      if (last.mode === "power-up") entry.progress = last.progress;
      if (last.mode === "io") entry.io = last.io;
      log.value += JSON.stringify(entry) + ",\n";
      navigator.clipboard?.writeText(JSON.stringify(entry)).catch(() => {});
    }
  });
  const loop = frameLoop(() => {});
  const clip = transport(loop, count, fps, () => {});
  clip.seek(params.has("t") ? Math.round(Number(params.get("t")) * fps) : 0);
  if (!params.has("pause")) clip.play(true);
  addEventListener("keydown", e => {
    if (e.target === log) return;
    if (e.code === "Space") { clip.toggle(true); e.preventDefault(); }
    if (e.code === "ArrowRight") clip.seek(clip.frame + (e.shiftKey ? fps : 1));
    if (e.code === "ArrowLeft") clip.seek(clip.frame - (e.shiftKey ? fps : 1));
    if (e.code === "Home") clip.seek(0);
    if (e.code === "KeyH") panel.classList.toggle("collapsed");
  });
  let previous = performance.now();
  loop.animate(now => {
    director.step(Math.min(0.1, (now - previous) / 1000));
    previous = now;
    render(clip.frame);
    status.textContent = `t ${last.t.toFixed(2)} s · tick ${last.tick.toFixed(1)} · frame ${clip.frame}/${count}` +
      (director.on ? ` · free camera ${model.stack.layoutPoint(camera.position.toArray()).join(", ")} · speed ${director.speed.toFixed(1)}` : "") +
      (clip.playing ? "" : " · paused");
    return true;
  });
})().catch(error => {
  document.body.dataset.filmError = error.stack || error.message;
  console.error(error);
});
