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
  const edit = resolveFilmShot(embedded("film-defaults"), shot, bake);
  const layout = parseLayout(def, lefs);
  const model = sceneModel(layout);
  const activity = activityFromBake(bake, layout, model.owners);
  const W = edit.width, H = edit.height, fps = edit.fps;
  const count = Math.round(edit.duration * fps);

  const renderer = new THREE.WebGLRenderer({ antialias: false });
  renderer.setPixelRatio(1);
  renderer.setSize(W, H, false);
  const tables = ownerTables(model);
  const mode = VIEWER_MODES.stack.build(model, tables, { renderer, look: edit.look, width: W, height: H,
    bloom: edit.bloom });
  const { silicon, post } = mode;
  const camera = new THREE.PerspectiveCamera(40, W / H, 0.05, 8000);
  const painter = stackPainter(activity, tables, silicon.uniforms, edit);
  const keys = cameraKeys(edit.camera);

  const output = document.getElementById("film");
  output.width = W;
  output.height = H;
  const ctx = output.getContext("2d");
  const hud = filmHud(ctx, W, H, { edit, activity, layout, stack: model.stack, camera, lift: silicon.lift,
    stageColor: painter.stageColor });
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
    fitClipPlanes(camera);
    silicon.update(camera, spacing, keys.scalar("gain", t, undefined), keys.scalar("fog", t, undefined),
      keys.scalar("strip", t, 1e3));
    const stage = { focus: keys.vector("focus", t, [1, 1, 1, 1, 1, 1, 1]), lift: keys.vector("lift", t, [0, 0, 0, 0, 0, 0, 0]),
      tint: keys.scalar("tint", t, 0), wash: keys.scalar("wash", t, 0), surface: keys.scalar("surface", t, 1) };
    stage.grid = keys.scalar("grid", t, stage.focus[OTHER]);
    painter.arrange(stage);
    painter.paint(tick, tau, keys.scalar("power", t, 1), stage);
    post.render(silicon.scene, camera, { strength: keys.scalar("bloom", t, 1), fade: keys.scalar("fade", t, 1),
      haze: keys.scalar("haze", t, 1), seed: frame % 97 });
    ctx.drawImage(renderer.domElement, 0, 0, W, H);
    hud(t, tick, stage);
    last = { t, tick, spacing };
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
      const entry = { t: +last.t.toFixed(2), ...key, spacing: +last.spacing.toFixed(2) };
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
