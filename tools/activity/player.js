"use strict";
const project = JSON.parse(document.querySelector("#project").textContent);
const { edit } = project;
const canvas = document.querySelector("canvas");
const ctx = canvas.getContext("2d");
const channels = new Map(project.channels.map((c) => [c.name, c]));
const colors = ["#73e5c4", "#ffbb78", "#95b8ff", "#e6a2ed", "#d8dc82", "#fb968a"];
const plate = document.createElement("canvas");
plate.width = canvas.width;
plate.height = canvas.height;
let shotIndex = -1,
  paths,
  frame = 0,
  terminalPoints,
  worldPoint;
const framing = new Map();
const { starts, count } = shotTimeline(edit);
for (const [i, shot] of edit.shots.entries())
  document.querySelector("#shots").add(new Option(shot.title, i));

function prepare(index) {
  const shot = edit.shots[index];
  const view = framing.get(index) || shot.view || project.die;
  const scale = Math.min(1100 / (view[2] - view[0]), 872 / (view[3] - view[1]));
  const px = (x) => 624 + (x - (view[0] + view[2]) / 2) * scale;
  const py = (y) => 518 - (y - (view[1] + view[3]) / 2) * scale;
  worldPoint = ([x, y]) => [
    (x - 624) / scale + (view[0] + view[2]) / 2,
    (518 - y) / scale + (view[1] + view[3]) / 2,
  ];
  const bg = plate.getContext("2d");
  bg.fillStyle = "#11191d";
  bg.fillRect(0, 0, 1920, 1080);
  bg.save();
  bg.beginPath();
  bg.rect(60, 70, 1128, 896);
  bg.clip();
  const [x0, y0, x1, y1] = project.die;
  bg.fillStyle = "#243037";
  bg.fillRect(px(x0), py(y1), (x1 - x0) * scale, (y1 - y0) * scale);
  bg.fillStyle = "#39484c";
  for (const [x, y, w, h] of project.cells)
    bg.fillRect(px(x), py(y + h), Math.max(1, w * scale - 0.5), Math.max(1, h * scale - 0.5));
  bg.restore();
  paths = shot.signals.map((name) =>
    channels.get(name).bits.map((bit) => {
      const path = new Path2D();
      for (const [, ax, ay, bx, by] of bit.segments) {
        path.moveTo(px(ax), py(ay));
        path.lineTo(px(bx), py(by));
      }
      return path;
    }),
  );
  terminalPoints = shot.signals.map((name) =>
    channels
      .get(name)
      .bits.map((bit) =>
        bit.terminals.map(([pin, x, y, role]) => ({ pin, x: px(x), y: py(y), role })),
      ),
  );
  shotIndex = index;
}

function label(text, x, y, size, color, mono = false, maxWidth = 610) {
  ctx.fillStyle = color;
  ctx.font = size + "px " + (mono ? "monospace" : "system-ui");
  ctx.fillText(text, x, y, maxWidth);
}

function render(requested) {
  frame = Math.max(0, Math.min(count - 1, requested));
  const index = starts.findLastIndex((start) => start <= frame);
  if (index !== shotIndex) prepare(index);
  const shot = edit.shots[index];
  const local = frame - starts[index];
  const tick = traceTick(shot, local);
  let first = 0,
    last = local;
  while (first < last) {
    const middle = Math.floor((first + last) / 2);
    if (traceTick(shot, middle) < tick) first = middle + 1;
    else last = middle;
  }
  const previousTick = first ? traceTick(shot, first - 1) : tick - 1;
  ctx.drawImage(plate, 0, 0);
  label(edit.design, 70, 54, 25, "#bad0cc", true);
  label(shot.title, 1240, 160, 55, "#fff3dc");
  const spacing = Math.min(144, 615 / shot.signals.length);
  const signals = shot.signals.map((name, n) => {
    const channel = channels.get(name);
    const value = sample(channel, tick);
    const color = colors[n % colors.length];
    const y = 270 + spacing * n;
    const mapped =
      channel.bits.length === channel.width
        ? ""
        : "  (" + channel.bits.length + "/" + channel.width + " routed)";
    label(name + mapped, 1240, y, Math.min(28, spacing * 0.28), color, true);
    const hex = /^[01]+$/.test(value) && value.length > 1;
    const display = hex
      ? "0x" +
        BigInt("0b" + value)
          .toString(16)
          .padStart(Math.ceil(value.length / 4), "0")
      : value;
    label(display, 1240, y + spacing * 0.43, Math.min(48, spacing * 0.42), "#f1f4ed", true);
    // Compare observed states across the preceding trace interval. A repeated
    // video frame at the same tick retains the transition for legibility.
    const changing = new Set();
    const end = eventIndex(channel, tick);
    for (let e = Math.max(1, eventIndex(channel, previousTick) + 1); e <= end; e++) {
      const old = channel.events[e - 1][1],
        next = channel.events[e][1];
      for (const bit of channel.bits)
        if (old[bit.offset] !== next[bit.offset]) changing.add(bit.offset);
    }
    return { channel, value, color, changing };
  });
  ctx.save();
  ctx.beginPath();
  ctx.rect(60, 70, 1128, 896);
  ctx.clip();
  // A halo marks an observed transition, even when the new level is zero.
  ctx.strokeStyle = "#ffe6ab";
  ctx.lineWidth = 7;
  ctx.globalAlpha = 0.7;
  signals.forEach(({ channel, changing }, n) =>
    channel.bits.forEach(({ offset }, b) => {
      if (changing.has(offset)) ctx.stroke(paths[n][b]);
    }),
  );
  // Draw deasserted wires first so they cannot obscure asserted signals.
  for (const high of [false, true]) {
    signals.forEach(({ channel, value, color }, n) =>
      channel.bits.forEach(({ offset }, b) => {
        const level = value[offset];
        if ((level === "1") !== high) return;
        ctx.strokeStyle = "xz".includes(level) ? "#bbb2c2" : color;
        ctx.globalAlpha = high ? 1 : 0.3;
        ctx.lineWidth = high ? 3.5 : 1.4;
        ctx.setLineDash("xz".includes(level) ? [5, 4] : []);
        ctx.stroke(paths[n][b]);
      }),
    );
  }
  ctx.setLineDash([]);
  ctx.globalAlpha = 1;
  signals.forEach(({ channel, value, color }, n) =>
    channel.bits.forEach(({ offset }, b) => {
      if (value[offset] !== "1") return;
      ctx.fillStyle = color;
      for (const pin of terminalPoints[n][b]) {
        if (pin.role === "source") {
          ctx.beginPath();
          ctx.arc(pin.x, pin.y, 4.5, 0, 2 * Math.PI);
          ctx.fill();
        } else {
          ctx.fillRect(pin.x - 2, pin.y - 2, 4, 4);
        }
      }
    }),
  );
  ctx.restore();
  label(
    "Bright  1      Dim  0      Dashed  X/Z      Gold  transition",
    70,
    1016,
    26,
    "#c0d2d0",
    false,
    1100,
  );
  label("●  Driver     ▪  Connected terminal", 70, 1054, 22, "#a8bab9");
  label("Trace tick  " + tick, 1240, 944, 34, "#d3ddda", true);
  label("Shot " + (index + 1) + " / " + edit.shots.length, 1240, 1016, 26, "#9eb3b2");
  document.querySelector("#seek").value = frame;
  document.querySelector("#shots").selectedIndex = index;
  document.querySelector("#position").value = frame + 1 + " / " + count;
}

const loop = frameLoop(() => {});
const playback = transport(loop, count, edit.fps, (next) => {
  render(next);
  document.querySelector("#play").textContent = playback.playing ? "Pause" : "Play";
});
function pause() {
  playback.pause();
}
function jump(f) {
  pause();
  playback.seek(f);
}
document.querySelector("#seek").max = count - 1;
document.querySelector("#seek").oninput = (event) => jump(Number(event.target.value));
document.querySelector("#back").onclick = () => jump(frame - 1);
document.querySelector("#forward").onclick = () => jump(frame + 1);
document.querySelector("#shots").onchange = (event) => jump(starts[event.target.selectedIndex]);
document.querySelector("#play").onclick = () => playback.toggle();
document.querySelector("#sources").textContent = [
  "Scope  " + edit.scope + "    VCD timescale  " + project.timescale,
  ...Object.entries({ ...project.sources, ...project.capture }).map(
    ([key, digest]) => key + " SHA-256  " + digest,
  ),
  ...project.channels.map(
    (c) => c.name + "    " + c.bits.length + "/" + c.width + " bits with routed wire",
  ),
].join("\n");
render(0);
// The encoder calls the same frame renderer as the timeline controls.
publishClip({ count, fps: edit.fps, render });

function pointer(event) {
  const bounds = canvas.getBoundingClientRect();
  return [
    ((event.clientX - bounds.left) * canvas.width) / bounds.width,
    ((event.clientY - bounds.top) * canvas.height) / bounds.height,
  ];
}
let cropStart;
canvas.onpointerdown = (event) => {
  const [x, y] = pointer(event);
  if (!event.shiftKey || x < 60 || x > 1188 || y < 70 || y > 966) return;
  pause();
  canvas.setPointerCapture(event.pointerId);
  cropStart = [x, y];
};
canvas.onpointermove = (event) => {
  if (!cropStart) return;
  render(frame);
  const [x, y] = pointer(event);
  ctx.strokeStyle = "#fff";
  ctx.lineWidth = 2;
  ctx.strokeRect(...cropStart, x - cropStart[0], y - cropStart[1]);
};
canvas.onpointerup = (event) => {
  if (!cropStart) return;
  const end = pointer(event);
  const a = worldPoint(cropStart),
    b = worldPoint(end);
  if (Math.abs(end[0] - cropStart[0]) > 8 && Math.abs(end[1] - cropStart[1]) > 8) {
    framing.set(shotIndex, [
      Math.min(a[0], b[0]),
      Math.min(a[1], b[1]),
      Math.max(a[0], b[0]),
      Math.max(a[1], b[1]),
    ]);
    prepare(shotIndex);
  }
  cropStart = null;
  render(frame);
};
canvas.onpointercancel = () => {
  cropStart = null;
  render(frame);
};
document.querySelector("#resetCrop").onclick = () => {
  framing.delete(shotIndex);
  prepare(shotIndex);
  render(frame);
};
canvas.onclick = (event) => {
  if (event.shiftKey) return;
  const [x, y] = pointer(event);
  const hits = [];
  const shot = edit.shots[shotIndex];
  const tick = traceTick(shot, frame - starts[shotIndex]);
  ctx.save();
  ctx.lineWidth = 8;
  for (let n = 0; n < paths.length; ++n) {
    const channel = channels.get(shot.signals[n]);
    const value = sample(channel, tick);
    paths[n].forEach((path, b) => {
      if (ctx.isPointInStroke(path, x, y)) {
        const bit = channel.bits[b];
        hits.push(
          bit.key +
            " = " +
            value[bit.offset] +
            "   " +
            bit.terminals.map(([pin, , , role]) => pin + " (" + role + ")").join(", "),
        );
      }
    });
  }
  ctx.restore();
  document.querySelector("#probe").textContent = hits.length
    ? hits.join(" · ")
    : "No selected wire at this point.";
};

let mark;
const cuts = [];
const status = document.querySelector("#editStatus");
document.querySelector("#mark").onclick = () => {
  mark = frame;
  document.querySelector("#marked").value = "Frame " + (frame + 1);
  status.value = "";
};
document.querySelector("#append").onclick = () => {
  if (mark === undefined || mark < starts[shotIndex] || mark > frame) {
    status.value = "Mark an earlier frame in the current shot first.";
    return;
  }
  const shot = edit.shots[shotIndex];
  const start = starts[shotIndex];
  const cut = {
    ...shot,
    from: traceTick(shot, mark - start),
    to: traceTick(shot, frame - start),
    frames: frame - mark + 1,
  };
  cut.ticks = Array.from({ length: cut.frames }, (_, i) => traceTick(shot, mark - start + i));
  if (framing.has(shotIndex)) cut.view = framing.get(shotIndex);
  cuts.push(cut);
  const item = document.createElement("li");
  item.textContent =
    cut.title + " · ticks " + cut.from + "–" + cut.to + " · " + cut.frames + " frames";
  document.querySelector("#cuts").append(item);
  status.value = "";
};
document.querySelector("#undo").onclick = () => {
  cuts.pop();
  document.querySelector("#cuts").lastElementChild?.remove();
};
document.querySelector("#save").onclick = () => {
  if (!cuts.length) {
    status.value = "Append a range first.";
    return;
  }
  const recipe = { ...edit, sha256: project.sources, shots: cuts };
  const file = new Blob([JSON.stringify(recipe, null, 2) + "\n"], { type: "application/json" });
  const link = document.createElement("a");
  link.href = URL.createObjectURL(file);
  link.download = edit.design + "-edit.json";
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 1000);
};
