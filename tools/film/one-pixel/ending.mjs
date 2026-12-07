// Writes ending.json: one continuous pull-back from a transistor to the whole die.
// Height grows at a constant logarithmic rate, so the apparent zoom speed never
// changes. Keys are dense and not eased; the camera holds at the top while the
// activity keeps running, and the teaser continues the same rate by scaling the
// frame (straight down onto a flat die, scaling and dollying look the same).
//   node tools/film/one-pixel/ending.mjs > tools/film/one-pixel/ending.json
// The SoC zoom in the middle of the teaser is the same move from the metal, faster:
//   SHOT=soc node tools/film/one-pixel/ending.mjs > tools/film/one-pixel/soc.json
const SOC = process.env.SHOT === 'soc';
const RATE = SOC ? 1.6 : 1.1;         // d ln(height) / ds
const H0 = SOC ? 8 : 1.3, H1 = 520, STEP = 0.2;
const RISE = Math.log(H1 / H0) / RATE; // seconds
const DURATION = SOC ? 6 : 11;
const start = SOC ? [96, 84] : [131.1, 158.2], centre = [125, 125];
const smooth = x => (x = Math.min(1, Math.max(0, x)), x * x * (3 - 2 * x));
// Looks keyed on log height, interpolated linearly in it.
const ramp = (pairs, h) => {
  const l = Math.log(h);
  if (l <= Math.log(pairs[0][0])) return pairs[0][1];
  for (let i = 1; i < pairs.length; ++i) {
    const [a, p] = pairs[i - 1], [b, q] = pairs[i];
    if (h <= b) return p + (q - p) * (l - Math.log(a)) / (Math.log(b) - Math.log(a));
  }
  return pairs.at(-1)[1];
};
const power = [[1.3, 1.5], [3.6, 1.0], [12, 0.75], [40, 0.7], [110, 0.9], [190, 1.4], [520, 2.0]];
const bloom = [[1.3, 1.0], [3.6, 0.8], [12, 0.6], [40, 0.6], [110, 0.8], [190, 1.1], [520, 1.3]];
const r3 = x => +x.toFixed(3);

const camera = [];
for (let s = 0; s <= RISE + 1e-9; s += STEP) {
  const h = H0 * Math.exp(RATE * s), u = Math.log(h / H0) / Math.log(H1 / H0);
  // Drift from the transistor to the die centre only once the view is wide.
  const p = smooth(Math.log(h / 100) / Math.log(H1 / 100));
  const x = start[0] + (centre[0] - start[0]) * p, y = start[1] + (centre[1] - start[1]) * p;
  camera.push({
    t: r3(s), ease: false,
    pos: [r3(x), r3(y), r3(h)], look: [r3(x), r3(y + 0.05), 0], fov: 40,
    spacing: r3((SOC ? 3 - 2 * smooth(u) : 2 - smooth(u)) + 2 * Math.sin(Math.PI * u) ** 2),
    strip: r3(Math.min(1000, 0.36 * Math.max(1, h / 3) ** 1.4)),
    power: r3(ramp(power, h)), bloom: r3(ramp(bloom, h)),
    fade: r3(smooth(s / 0.3)),
  });
}
const top = camera.at(-1);
camera.push({ ...top, t: r3(RISE), ease: false, pos: [centre[0], centre[1], H1], look: [centre[0], centre[1] + 0.05, 0], spacing: 1, strip: 1000 });
camera.push({ ...camera.at(-1), t: DURATION });

const shot = {
  title: SOC ? 'One pixel: metal to die, the SoC zoom' : 'One pixel: transistor to die, one continuous pull-back',
  duration: DURATION, titles: [],
  // The same capture window as before, about 30 ticks a second.
  time: SOC ? [[0, 300], [DURATION, 480]] : [[0, 180], [DURATION, 514]],
  camera, captions: [], width: 960, height: 540,
  trace: { from: 4, to: 518 },
};
const base = JSON.parse((await import('node:fs')).readFileSync(new URL('./pixel.json', import.meta.url)));
shot.requiredWrite = base.requiredWrite;
shot.programs = base.programs;
process.stdout.write(JSON.stringify(shot, null, 1) + '\n');
console.error(`rise ${RISE.toFixed(3)} s, ${camera.length} keys`);
