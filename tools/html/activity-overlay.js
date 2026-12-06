"use strict";

// Optional playback is attached after the physical scene has opened.
function attachActivity(layout, files, layers, instances, draw) {
  const input = document.getElementById("activityFile");
  const status = document.getElementById("activityStatus");
  const slider = document.getElementById("activityFrame");
  const play = document.getElementById("activityPlay");
  const controls = document.getElementById("activityControls");
  let project, channels, timeline, animation, request = 0;
  let meshes = [], ranges = [], routes, currentShot = -1;
  const colors = { "1": new THREE.Color(0x83ffbb), "0": new THREE.Color(0x405967),
    x: new THREE.Color(0xc79ec8), z: new THREE.Color(0xc79ec8) };
  let sourceHashes;
  function clearMeshes() {
    for (const mesh of meshes) {
      mesh.removeFromParent();
      mesh.material.dispose();
      mesh.dispose();
    }
    meshes = [];
    ranges = [];
  }
  function buildShot(shot) {
    clearMeshes();
    const groups = new Map();
    for (const name of shot.signals) for (const bit of channels.get(name).bits) {
      const perLayer = new Map();
      for (const [layer, ax, ay, bx, by, w] of routes.get(bit.key) || []) {
        if (!perLayer.has(layer)) perLayer.set(layer, []);
        perLayer.get(layer).push([(ax+bx)/2, (ay+by)/2, .11, Math.abs(ax-bx)+w, .2, Math.abs(ay-by)+w]);
      }
      for (const [layer, boxes] of perLayer) {
        if (!groups.has(layer)) groups.set(layer, { boxes: [], spans: [] });
        const group = groups.get(layer);
        group.spans.push({ name, offset: bit.offset, start: group.boxes.length, length: boxes.length });
        for (const box of boxes) group.boxes.push(box);
      }
    }
    for (const [layer, group] of groups) {
      const mesh = instances(group.boxes, new THREE.MeshBasicMaterial({ color: 0xffffff }));
      layers.get(layer).add(mesh);
      meshes.push(mesh);
      for (const span of group.spans) ranges.push({ ...span, mesh });
    }
  }
  function pause() {
    cancelAnimationFrame(animation);
    animation = undefined;
    play.textContent = "Play";
  }
  function frame(index) {
    const i = timeline.starts.findLastIndex(start => start <= index);
    const shot = project.edit.shots[i];
    if (i !== currentShot) {
      buildShot(shot);
      currentShot = i;
    }
    const tick = traceTick(shot, index - timeline.starts[i]);
    const values = new Map(shot.signals.map(name => [name, sample(channels.get(name), tick)]));
    for (const range of ranges) {
      const state = values.get(range.name)[range.offset];
      if (range.state === state) continue;
      for (let j = range.start; j < range.start + range.length; ++j) range.mesh.setColorAt(j, colors[state]);
      range.mesh.instanceColor.needsUpdate = true;
      range.state = state;
    }
    status.textContent = shot.title + " · tick " + tick + " · " + [...values].map(([name, v]) =>
      name + " = " + (/^[01]+$/.test(v) && v.length > 1 ? "0x" + BigInt("0b" + v).toString(16) : v)).join(" · ");
    slider.value = index;
    draw();
  }
  input.onchange = async () => {
    const sequence = ++request;
    const file = input.files[0];
    if (!file) return;
    try {
      const text = await file.text();
      const block = /<script id="project" type="application\/json">([\s\S]*?)<\/script>/.exec(text);
      if (!block) throw Error("Choose a compiled circuit activity HTML file.");
      const next = JSON.parse(block[1]);
      if (next.format !== "doom-cpu.activity.v1") throw Error("Unsupported activity clip format.");
      if (!sourceHashes) {
        sourceHashes = await Promise.all(files.map(async f => {
          const digest = await crypto.subtle.digest("SHA-256", await f.arrayBuffer());
          return Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, "0")).join("");
        }));
      }
      if (sequence !== request) return;
      if (next.geometry?.def !== sourceHashes[0] ||
          JSON.stringify(next.geometry.lefs) !== JSON.stringify(sourceHashes.slice(1).sort()))
        throw Error("This clip belongs to a different DEF or LEF set.");
      const nextChannels = new Map(next.channels.map(c => [c.name, c]));
      const nextTimeline = shotTimeline(next.edit);
      if (!nextTimeline.count || next.edit.shots.some(s => s.signals.some(name => !nextChannels.has(name))))
        throw Error("Incomplete activity timeline.");
      routes ??= new Map(layout.nets.map(([key,,segments]) => [key.replace(/\\([\[\]])/g, "$1"), segments]));
      pause();
      currentShot = -1;
      project = next;
      channels = nextChannels;
      timeline = nextTimeline;
      controls.hidden = false;
      slider.max = timeline.count - 1;
      frame(0);
    } catch (error) {
      if (sequence === request) status.textContent = error.message;
    }
  };
  slider.oninput = () => { pause(); frame(Number(slider.value)); };
  play.onclick = () => {
    if (animation !== undefined) return pause();
    const initial = Number(slider.value) === timeline.count - 1 ? 0 : Number(slider.value);
    const start = performance.now();
    function next(now) {
      const f = Math.min(timeline.count - 1, initial + Math.floor((now-start) * project.edit.fps/1000));
      frame(f);
      if (f === timeline.count - 1) pause();
      else animation = requestAnimationFrame(next);
    }
    animation = requestAnimationFrame(next);
  };
  return () => { ++request; pause(); clearMeshes(); };
}
