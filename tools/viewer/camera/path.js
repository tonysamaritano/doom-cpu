"use strict";

// Camera paths across scales, in plain arrays so Node can check shots.
//
// A pose aims the camera at `look` ([DEF x, DEF y, height] in µm) from
// `distance` µm away, `azimuth` degrees around the target (0 puts the camera
// south of it) and `elevation` degrees above the die plane.
//
// Between two poses the target and distance follow the van Wijk & Nuij
// optimal zoom-and-pan path (rho = sqrt 2): the image moves at a constant
// perceived speed, zooming out as far as a pan needs and back in. A pure zoom
// is exponential in distance, so a move from a gate at 3 µm to the full chip
// at 1,500 µm spends equal time on every factor of ten. Azimuth turns the
// short way and elevation interpolates linearly.
//
// A flight is a run of keys flown without stopping: every key between its
// first and last has `through: true`. The flight covers its poses at one
// speed profile (ease in, cruise, ease out with continuous acceleration) and
// passes through each key at the time that profile reaches it, so the times
// authored on `through` keys are replaced.

const PATH_RHO = Math.SQRT2;
const DEG = Math.PI / 180;

function poseOfKey(key) {
  if (Number.isFinite(key.distance) && key.distance > 0)
    return {
      look: key.look.slice(),
      distance: key.distance,
      azimuth: key.azimuth ?? 0,
      elevation: key.elevation ?? 55,
    };
  const [dx, dy, dz] = key.pos.map((v, i) => v - key.look[i]);
  const distance = Math.hypot(dx, dy, dz);
  if (!(distance > 0)) throw Error("Camera key at " + key.t + " s looks at its own position");
  return {
    look: key.look.slice(),
    distance,
    azimuth: Math.atan2(dx, -dy) / DEG,
    elevation: Math.atan2(dz, Math.hypot(dx, dy)) / DEG,
  };
}

function poseEye({ look, distance, azimuth, elevation }) {
  const horizontal = distance * Math.cos(elevation * DEG);
  return [
    look[0] + horizontal * Math.sin(azimuth * DEG),
    look[1] - horizontal * Math.cos(azimuth * DEG),
    look[2] + distance * Math.sin(elevation * DEG),
  ];
}

// One pose-to-pose segment: length in e-folds of zoom (plus turning, one
// radian counting as one e-fold) and a sampler over its arc-length fraction.
function poseSegment(a, b, rho = PATH_RHO) {
  const w0 = a.distance,
    w1 = b.distance;
  const dx = b.look[0] - a.look[0],
    dy = b.look[1] - a.look[1];
  const u1 = Math.hypot(dx, dy);
  let S, at;
  if (u1 < 1e-9 * Math.max(w0, w1)) {
    const k = Math.log(w1 / w0);
    S = Math.abs(k) / rho;
    at = (f) => ({ u: 0, w: w0 * Math.exp(k * f) });
  } else {
    const b0 = (w1 * w1 - w0 * w0 + rho ** 4 * u1 * u1) / (2 * w0 * rho * rho * u1);
    const b1 = (w1 * w1 - w0 * w0 - rho ** 4 * u1 * u1) / (2 * w1 * rho * rho * u1);
    const r0 = Math.log(-b0 + Math.sqrt(b0 * b0 + 1)),
      r1 = Math.log(-b1 + Math.sqrt(b1 * b1 + 1));
    S = (r1 - r0) / rho;
    at = (f) => {
      const s = f * S;
      return {
        u: (w0 / (rho * rho)) * (Math.cosh(r0) * Math.tanh(rho * s + r0) - Math.sinh(r0)),
        w: (w0 * Math.cosh(r0)) / Math.cosh(rho * s + r0),
      };
    };
  }
  const turn =
    Math.atan2(Math.sin((b.azimuth - a.azimuth) * DEG), Math.cos((b.azimuth - a.azimuth) * DEG)) /
    DEG;
  const climb = b.elevation - a.elevation;
  const length = Math.hypot(S, turn * DEG, climb * DEG);
  function sample(f) {
    if (f <= 0) return { ...a, look: a.look.slice() };
    if (f >= 1) return { ...b, look: b.look.slice() };
    const { u, w } = at(f);
    const along = u1 > 0 ? u / u1 : f;
    return {
      look: [
        a.look[0] + dx * along,
        a.look[1] + dy * along,
        a.look[2] + (b.look[2] - a.look[2]) * along,
      ],
      distance: w,
      azimuth: a.azimuth + turn * f,
      elevation: a.elevation + climb * f,
    };
  }
  return { length, sample };
}

// Ease in, cruise and ease out: position over normalised time with
// continuous velocity and acceleration. `ramp` is each end's share of time.
function flightProfile(ramp = 0.3) {
  const a = Math.min(0.5, Math.max(1e-3, ramp)),
    peak = 1 / (1 - a);
  const head = (x) => peak * a * (x * x * x - (x * x * x * x) / 2);
  const f = (t) =>
    t <= 0
      ? 0
      : t >= 1
        ? 1
        : t < a
          ? head(t / a)
          : t <= 1 - a
            ? peak * (a / 2 + t - a)
            : 1 - head((1 - t) / a);
  function inverse(y) {
    let lo = 0,
      hi = 1;
    for (let i = 0; i < 60; ++i) {
      const m = (lo + hi) / 2;
      if (f(m) < y) lo = m;
      else hi = m;
    }
    return (lo + hi) / 2;
  }
  return { at: f, inverse };
}

// C1 Hermite spline through values at increasing knots, with tangents that
// average the neighbouring slopes by span (non-uniform Catmull-Rom).
function hermiteSpline(knots, values) {
  const n = knots.length,
    dim = values[0].length;
  const slope = (i, j) => values[j].map((v, k) => (v - values[i][k]) / (knots[j] - knots[i]));
  const tangents = values.map((_, i) => {
    if (i === 0) return slope(0, 1);
    if (i === n - 1) return slope(n - 2, n - 1);
    const a = slope(i - 1, i),
      b = slope(i, i + 1),
      h0 = knots[i] - knots[i - 1],
      h1 = knots[i + 1] - knots[i];
    return a.map((v, k) => (v * h1 + b[k] * h0) / (h0 + h1));
  });
  return (x) => {
    let i = knots.findLastIndex((k) => k <= x);
    i = Math.min(Math.max(0, i), n - 2);
    const h = knots[i + 1] - knots[i],
      s = h > 0 ? Math.min(1, Math.max(0, (x - knots[i]) / h)) : 0;
    const s2 = s * s,
      s3 = s2 * s;
    const h00 = 2 * s3 - 3 * s2 + 1,
      h10 = s3 - 2 * s2 + s,
      h01 = -2 * s3 + 3 * s2,
      h11 = s3 - s2;
    return Array.from(
      { length: dim },
      (_, k) =>
        h00 * values[i][k] +
        h10 * h * tangents[i][k] +
        h01 * values[i + 1][k] +
        h11 * h * tangents[i + 1][k],
    );
  };
}

// A flight through waypoints. Zoom (log distance), heading and elevation run
// on one C1 spline over path length, so their rates carry smoothly through
// each mark. The target runs on its own spline over distance-weighted path
// length, so a pan covers the same share of the frame whether the camera is
// at a gate or over the whole chip.
function waypointFlight(states, starts) {
  const headings = [states[0].azimuth];
  for (let i = 1; i < states.length; ++i) {
    const d = states[i].azimuth - states[i - 1].azimuth;
    headings.push(headings[i - 1] + Math.atan2(Math.sin(d * DEG), Math.cos(d * DEG)) / DEG);
  }
  const view = hermiteSpline(
    starts,
    states.map((p, i) => [Math.log(p.distance), headings[i], p.elevation]),
  );
  const total = starts.at(-1),
    samples = 1024,
    weight = [0];
  for (let i = 1; i <= samples; ++i) {
    const c0 = (total * (i - 1)) / samples,
      c1 = (total * i) / samples;
    weight.push(weight[i - 1] + ((c1 - c0) * (Math.exp(view(c0)[0]) + Math.exp(view(c1)[0]))) / 2);
  }
  const weighted = (c) => {
    const x = Math.min(samples, Math.max(0, (c / total) * samples)),
      i = Math.min(samples - 1, Math.floor(x));
    return weight[i] + (weight[i + 1] - weight[i]) * (x - i);
  };
  const lookKnots = starts.map(weighted);
  for (let i = 1; i < lookKnots.length; ++i)
    lookKnots[i] = Math.max(lookKnots[i], lookKnots[i - 1] + 1e-9);
  const target = hermiteSpline(
    lookKnots,
    states.map((p) => p.look),
  );
  return (c) => {
    const [logDistance, azimuth, elevation] = view(c);
    return { look: target(weighted(c)), distance: Math.exp(logDistance), azimuth, elevation };
  };
}

// Resolve flights in a sorted list of resolved camera keys (pos and look
// set on every pose key). Returns the keys with through-key times replaced,
// plus the flights for sampling.
function planFlights(keys) {
  const out = keys.map((k) => ({ ...k }));
  const poses = out.filter((k) => k.pos && k.look);
  const flights = [];
  for (let a = 0; a < poses.length - 1; ++a) {
    let b = a + 1;
    while (b < poses.length - 1 && poses[b].through) ++b;
    if (b === a + 1 && !poses[a].flight) continue;
    const members = poses.slice(a, b + 1);
    if (members.at(-1).through) throw Error("A flight must end on a key without through");
    const states = members.map(poseOfKey);
    const segments = states.slice(1).map((pose, i) => poseSegment(states[i], pose, members[i].rho));
    const starts = [0];
    for (const s of segments) starts.push(starts.at(-1) + s.length);
    const total = starts.at(-1);
    const t0 = members[0].t,
      t1 = members.at(-1).t;
    const profile = flightProfile(
      Number.isFinite(members[0].ramp)
        ? members[0].ramp
        : Number.isFinite(members[0].accel)
          ? members[0].accel / (t1 - t0)
          : 0.3,
    );
    members.forEach((key, i) => {
      if (i > 0 && i < members.length - 1)
        key.t = total > 0 ? t0 + (t1 - t0) * profile.inverse(starts[i] / total) : t0;
      // A key can end one flight and start the next.
      key.flightAt = { ...key.flightAt, [flights.length]: starts[i] };
    });
    // Two marks fly the optimal zoom-and-pan path; more marks fly a spline.
    const spline = members.length > 2 && total > 0 ? waypointFlight(states, starts) : null;
    const progress = (t) => total * profile.at((t - t0) / (t1 - t0));
    flights.push({
      keys: members,
      t0,
      t1,
      total,
      starts,
      progress,
      sample(t) {
        const c = progress(t);
        if (spline) return spline(c);
        const length = segments[0].length;
        return segments[0].sample(length > 0 ? c / length : 1);
      },
    });
    a = b - 1;
  }
  out.sort((x, y) => x.t - y.t);
  return { keys: out, flights };
}

// The keyed camera of a resolved shot: eye and target at any time, and the
// fraction of a span a scalar has covered. The film (camera/keys.js) and the
// offline review share it, so a checked path is the rendered path.
const smoothSpan = (x) => x * x * x * (x * (6 * x - 15) + 10);
function cameraPath(input) {
  const sided = input.find((k) => "pos" in k !== "look" in k);
  if (sided) throw Error("Camera key at " + sided.t + " s needs both pos and look");
  const { keys, flights } = planFlights(input);
  const clamp = (x) => Math.min(1, Math.max(0, x));
  function segment(list, t) {
    let i = list.findLastIndex((k) => k.t <= t);
    if (i < 0) i = 0;
    if (i >= list.length - 1) return [list.length - 1, list.length - 1, 0];
    return [i, i + 1, (t - list[i].t) / (list[i + 1].t - list[i].t)];
  }
  function shared(a, b) {
    for (const index in a.flightAt ?? {})
      if (b.flightAt && index in b.flightAt) return Number(index);
    return -1;
  }
  // How far along the span from list[i] to list[j] the value is at t.
  function fraction(list, i, j, u, t) {
    if (i === j) return 0;
    const index = shared(list[i], list[j]);
    if (index >= 0) {
      const flight = flights[index],
        from = list[i].flightAt[index],
        to = list[j].flightAt[index];
      return to > from ? clamp((flight.progress(t) - from) / (to - from)) : clamp(u);
    }
    return list[i].ease === false ? clamp(u) : smoothSpan(clamp(u));
  }
  const poses = keys.filter((k) => k.pos && k.look);
  const lerp3 = (a, b, f) => a.map((v, k) => v + (b[k] - v) * f);
  function catmull(name, i, j, s) {
    const p = (k) => poses[Math.min(poses.length - 1, Math.max(0, k))][name];
    const [p0, p1, p2, p3] = [p(i - 1), p(i), p(j), p(j + 1)],
      s2 = s * s,
      s3 = s2 * s;
    return p1.map(
      (_, k) =>
        0.5 *
        (2 * p1[k] +
          (p2[k] - p0[k]) * s +
          (2 * p0[k] - 5 * p1[k] + 4 * p2[k] - p3[k]) * s2 +
          (3 * p1[k] - p0[k] - 3 * p2[k] + p3[k]) * s3),
    );
  }
  // { eye, look, distance } at time t.
  function at(t) {
    const [i, j, u] = segment(poses, t);
    const a = poses[i],
      b = poses[j];
    if (i === j) return { eye: a.pos.slice(), look: a.look.slice() };
    const index = shared(a, b);
    let pose;
    if (index >= 0) pose = flights[index].sample(t);
    else if (Number.isFinite(a.distance) && Number.isFinite(b.distance))
      pose = poseSegment(poseOfKey(a), poseOfKey(b), a.rho).sample(fraction(poses, i, j, u, t));
    if (pose) return { eye: poseEye(pose), look: pose.look };
    const s = fraction(poses, i, j, u, t);
    if (a.anchor || b.anchor)
      return { eye: lerp3(a.pos, b.pos, s), look: lerp3(a.look, b.look, s) };
    return { eye: catmull("pos", i, j, s), look: catmull("look", i, j, s) };
  }
  function scalar(name, t, fallback) {
    const list = keys.filter((k) => name in k);
    if (!list.length) return fallback;
    const [i, j, u] = segment(list, t);
    const f = fraction(list, i, j, u, t);
    return Array.isArray(list[i][name])
      ? list[i][name].map((v, k) => v + (list[j][name][k] - v) * f)
      : list[i][name] + (list[j][name] - list[i][name]) * f;
  }
  const step = (name, t, fallback) =>
    keys.findLast((key) => key.t <= t && name in key)?.[name] ?? fallback;
  return { keys, flights, at, scalar, step };
}

// Camera samples of a resolved shot, for checking a path without a browser.
// Reports the largest frame-to-frame changes in zoom (e-folds), image pan
// (fractions of the view distance) and turning (degrees), and how sharply
// each changes, so a review can flag jumps before rendering.
function pathMotion(path, duration, fps) {
  const frames = Math.round(duration * fps);
  const samples = [];
  for (let f = 0; f <= frames; ++f) {
    const { eye, look } = path.at(f / fps);
    const d = eye.map((v, k) => v - look[k]);
    const distance = Math.hypot(...d);
    samples.push({
      look,
      distance,
      heading: Math.atan2(d[0], -d[1]),
      pitch: Math.asin(d[2] / distance),
      fov: path.scalar("fov", f / fps, keyDefault(FILM_KEYS, "fov")),
    });
  }
  // Per frame: zoom in e-folds (distance and lens), image pan in view
  // heights, and turning in degrees.
  const steps = samples.slice(1).map((p, i) => {
    const q = samples[i],
      half = (deg) => Math.tan((deg * DEG) / 2);
    const zoom = Math.log((p.distance * half(p.fov)) / (q.distance * half(q.fov)));
    const pan =
      Math.hypot(...p.look.map((v, k) => v - q.look[k])) /
      (2 * Math.min(p.distance, q.distance) * half(p.fov));
    const turn =
      (Math.abs(Math.atan2(Math.sin(p.heading - q.heading), Math.cos(p.heading - q.heading))) +
        Math.abs(p.pitch - q.pitch)) /
      DEG;
    return { frame: i + 1, zoom, pan, turn };
  });
  const report = { frames };
  for (const name of ["zoom", "pan", "turn"]) {
    const peak = steps.reduce(
      (m, s) => (Math.abs(s[name]) > Math.abs(m[name]) ? s : m),
      steps[0] ?? { [name]: 0, frame: 0 },
    );
    // Jolt: the largest frame-to-frame change in speed, relative to the
    // move's peak speed. A smooth move stays small; a cut or kink spikes.
    let jolt = 0,
      at = 0;
    steps.slice(1).forEach((s, i) => {
      const d = Math.abs(Math.abs(s[name]) - Math.abs(steps[i][name]));
      if (d > jolt) {
        jolt = d;
        at = s.frame;
      }
    });
    report[name] = {
      peak: Math.abs(peak[name]),
      peakFrame: peak.frame,
      jolt: Math.abs(peak[name]) > 1e-6 ? jolt / Math.abs(peak[name]) : 0,
      joltFrame: at,
    };
  }
  return report;
}
