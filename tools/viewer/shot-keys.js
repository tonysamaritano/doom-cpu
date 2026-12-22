"use strict";

// Every key a shot can set, declared once. This is the control surface for
// the camera and the renderer: the film and lineup runtimes read each value
// with its default from here, the shot resolvers (timeline.js) reject a key
// that is not listed or out of range, and docs/architecture/shot-keys.md is
// generated from it (node tools/film/keys.mjs --write).
//
// A key is { kind, doc, default?, min?, max?, above?, unit? }. Kinds:
//   number   a finite number in [min, max]; `above` is an exclusive minimum
//   vec3     [x, y, z]            stages  seven numbers, one per stage
//   string   any string           flag    true or false
//   mode     a viewer mode name (the table says which modes it accepts)
// Values interpolate across only the keys that set them, except `step` keys,
// which hold from their key until the next.
const STAGE_ORDER = "fetch, decode, execute, memory, write back, register file, other";

const FILM_KEYS = {
  // ---- When, and where the camera is ----------------------------------------
  t: {
    kind: "number",
    min: 0,
    unit: "s",
    group: "Timing",
    doc: "Time of the key. Keys are in increasing time.",
  },
  anchor: {
    kind: "string",
    group: "Pose",
    doc: "Aim at a layout target: `die`, `pad:<name>`, `pin:<name>`, `macro:<name>`, `cell:<instance>`, `subsystem:<id>`, `art:doom`. Needs `distance`; resolves to `pos` and `look`.",
  },
  distance: {
    kind: "number",
    above: 0,
    unit: "µm",
    group: "Pose",
    doc: "Camera distance from the anchor. Between two posed keys the zoom is exponential.",
  },
  azimuth: {
    kind: "number",
    default: 0,
    unit: "°",
    group: "Pose",
    doc: "Heading around the anchor. 0 places the camera south of it.",
  },
  elevation: {
    kind: "number",
    min: 0,
    max: 90,
    default: 55,
    unit: "°",
    group: "Pose",
    doc: "Angle above the die plane. 90 looks straight down.",
  },
  targetHeight: {
    kind: "number",
    default: 0,
    unit: "µm",
    group: "Pose",
    doc: "Height of the aim point above the substrate.",
  },
  pos: {
    kind: "vec3",
    unit: "[DEF x µm, DEF y µm, height]",
    group: "Pose",
    doc: "Literal eye position. Set with `look`, or use `anchor`.",
  },
  look: {
    kind: "vec3",
    unit: "[DEF x µm, DEF y µm, height]",
    group: "Pose",
    doc: "Literal aim point. Set with `pos`.",
  },
  // ---- Lens ---------------------------------------------------------------------
  fov: {
    kind: "number",
    above: 0,
    max: 179,
    default: 40,
    unit: "°",
    group: "Lens",
    doc: "Vertical field of view.",
  },
  screen: {
    kind: "number",
    min: -1,
    max: 1,
    default: 0,
    group: "Lens",
    doc: "Where the aim point sits across the frame: -1 left edge, 0 centre, 1 right edge. Shifts the lens, so perspective is unchanged.",
  },
  // ---- How the camera moves between keys ----------------------------------------
  through: {
    kind: "flag",
    group: "Motion",
    doc: "A middle key of one continuous flight. The runtime replaces its time.",
  },
  flight: { kind: "flag", group: "Motion", doc: "Fly to the next posed key as a one-mark flight." },
  ramp: {
    kind: "number",
    above: 0,
    max: 0.5,
    group: "Motion",
    doc: "On a flight's first key: each end's share of the easing.",
  },
  ease: {
    kind: "flag",
    group: "Motion",
    doc: "false makes the span after this key linear (a hard cut uses it).",
  },
  // ---- What is drawn ------------------------------------------------------------
  mode: {
    kind: "mode",
    step: true,
    group: "Scene",
    doc: "Viewer mode from this key on: silicon, stack, subsystems, io, cycle, power-up, die, wafer.",
  },
  dissolve: {
    kind: "number",
    above: 0,
    step: true,
    unit: "s",
    group: "Scene",
    doc: "On a `mode` key: crossfade from the previous mode over this time.",
  },
  io: {
    kind: "string",
    step: true,
    group: "Scene",
    doc: "I/O mode: the `pad:` or `pin:` anchor to follow.",
  },
  spacing: {
    kind: "number",
    above: 0,
    default: 1,
    group: "Scene",
    doc: "Vertical exaggeration of the metal stack. Ease it; never jump it near the camera.",
  },
  strip: {
    kind: "number",
    above: 0,
    default: 1000,
    unit: "µm",
    group: "Scene",
    doc: "Delayering height: metal and dielectric above it are etched away. 12 is above every layer, 0.36 leaves the transistors. Stack modes only.",
  },
  explode: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Scene",
    doc: "Lift each subsystem onto its own layer.",
  },
  progress: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Scene",
    doc: "Power-up mode: how far power has spread.",
  },
  live: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Scene",
    doc: "Mix the recorded switching into the subsystem colours.",
  },
  // ---- Renderer -----------------------------------------------------------------
  fade: {
    kind: "number",
    min: 0,
    max: 1,
    default: 1,
    group: "Renderer",
    doc: "Fade from black: 0 black, 1 full picture.",
  },
  bloom: { kind: "number", min: 0, default: 1, group: "Renderer", doc: "Bloom strength." },
  haze: {
    kind: "number",
    min: 0,
    default: 1,
    group: "Renderer",
    doc: "Atmospheric haze strength.",
  },
  power: {
    kind: "number",
    min: 0,
    default: 1,
    group: "Renderer",
    doc: "Switching glow intensity in the stack.",
  },
  gain: {
    kind: "number",
    above: 0,
    group: "Renderer",
    doc: "Exposure gain. Unset follows `spacing`.",
  },
  fog: {
    kind: "number",
    min: 0,
    group: "Renderer",
    doc: "Depth fog density. Unset uses the stack's own.",
  },
  // ---- Pipeline stages (stack mode) ------------------------------------------------
  focus: {
    kind: "stages",
    default: [1, 1, 1, 1, 1, 1, 1],
    group: "Stages",
    doc: `Visibility per stage (${STAGE_ORDER}). Under 0.01 removes a stage.`,
  },
  lift: {
    kind: "stages",
    default: [0, 0, 0, 0, 0, 0, 0],
    unit: "scene units",
    group: "Stages",
    doc: "Height per stage, for an exploded view of the stages.",
  },
  tint: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Stages",
    doc: "Switching and held light take the stage colours.",
  },
  wash: {
    kind: "number",
    min: 0,
    default: 0,
    group: "Stages",
    doc: "Steady glow in each stage's colour.",
  },
  surface: {
    kind: "number",
    min: 0,
    default: 1,
    group: "Stages",
    doc: "Brightness of bare metal and silicon. Lower it so stage light reads.",
  },
  dieLight: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    unit: "turns",
    group: "Look",
    doc: "Phase of the rotating die light.",
  },
  texel: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Look",
    doc: "Texel-pipeline highlight strength.",
  },
  scope: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Look",
    doc: "Digital scope opacity.",
  },
  grid: {
    kind: "number",
    min: 0,
    group: "Stages",
    doc: "Visibility of power straps and fill. Unset follows the last `focus` value.",
  },
};

// A lineup (lineup.js): its composition and each chip's own camera.
const LINEUP_RING_KEYS = {
  t: FILM_KEYS.t,
  spin: {
    kind: "number",
    default: 0,
    unit: "°",
    group: "Ring",
    doc: "Turntable angle. Chip i sits at spin + 360·i/n; 0 faces the camera.",
  },
  radius: {
    kind: "number",
    above: 0,
    default: 2.7,
    group: "Ring",
    doc: "Ring radius (ring units).",
  },
  tilt: {
    kind: "number",
    min: -90,
    max: 90,
    default: 24,
    unit: "°",
    group: "Ring",
    doc: "How far the ring camera looks down.",
  },
  distance: {
    kind: "number",
    above: 0,
    default: 9,
    group: "Ring",
    doc: "Ring camera distance (ring units).",
  },
  scale: { kind: "number", above: 0, default: 2.2, group: "Ring", doc: "Sprite size on the ring." },
  lift: { kind: "number", default: 0.7, group: "Ring", doc: "Raises the ring in frame." },
  card: {
    kind: "number",
    above: 0,
    default: 0.42,
    group: "Ring",
    doc: "Card size on the ring (1 is the comparison size).",
  },
  compare: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Ring",
    doc: "0 in the lineup, 1 lifted side by side.",
  },
  callout: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Ring",
    doc: "Comparison callout reveal.",
  },
  rowScale: {
    kind: "number",
    above: 0,
    max: 1,
    default: 0.96,
    group: "Row",
    doc: "Horizontal row width as a fraction of the safe frame. Dies share one scale.",
  },
  rowY: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0.66,
    unit: "frame heights",
    group: "Row",
    doc: "Bottom edge of the row's chips, above the cards.",
  },
  fade: FILM_KEYS.fade,
};
const LINEUP_VIEW_KEYS = {
  t: FILM_KEYS.t,
  mode: {
    kind: "mode",
    modes: ["die", "subsystems"],
    step: true,
    group: "Chip view",
    doc: "die or subsystems.",
  },
  dissolve: FILM_KEYS.dissolve,
  azimuth: {
    kind: "number",
    default: 0,
    unit: "°",
    group: "Chip view",
    doc: "Heading around the chip.",
  },
  elevation: {
    kind: "number",
    min: 0,
    max: 90,
    default: 90,
    unit: "°",
    group: "Chip view",
    doc: "Angle above the die plane.",
  },
  distance: {
    kind: "number",
    above: 0,
    default: 1.75,
    unit: "die spans",
    group: "Chip view",
    doc: "Camera distance in die widths (not µm: every chip is framed to its own die).",
  },
  explode: FILM_KEYS.explode,
  emphasis: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Chip view",
    doc: "Brighten the highlighted subsystem and dim the rest.",
  },
  select: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Chip view",
    doc: "Selection pop before the chip lifts out.",
  },
  redactName: {
    kind: "number",
    min: 0,
    max: 1,
    group: "Chip view",
    doc: "Pixelate the name (default: 1 if the chip's `redact` lists it).",
  },
  redactStats: {
    kind: "number",
    min: 0,
    max: 1,
    group: "Chip view",
    doc: "Pixelate the stats line.",
  },
  redactFps: {
    kind: "number",
    min: 0,
    max: 1,
    group: "Chip view",
    doc: "Pixelate the frame rate.",
  },
  stage: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Placement",
    doc: "Blend from the lineup or comparison place to the stage rect (stageX, stageY, stageSize).",
  },
  stageX: {
    kind: "number",
    default: 0.5,
    unit: "frame widths",
    group: "Placement",
    doc: "Die centre on stage. Below 0 or above 1 is off screen.",
  },
  stageY: {
    kind: "number",
    default: 0.44,
    unit: "frame heights",
    group: "Placement",
    doc: "Die centre on stage.",
  },
  stageSize: {
    kind: "number",
    above: 0,
    default: 0.6,
    unit: "frame heights",
    group: "Placement",
    doc: "Die size on stage.",
  },
  focus: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Chip view",
    doc: "Frame the logic core (the non-structural subsystems) instead of the whole die. The sprite holds that region; stageSize sizes it.",
  },
  aim: {
    kind: "number",
    min: 0,
    max: 1,
    default: 0,
    group: "Chip view",
    doc: "Move the framing onto the comparison's highlighted subsystem, at its layer's height. stageSize then sizes that block.",
  },
  opacity: {
    kind: "number",
    min: 0,
    max: 1,
    default: 1,
    group: "Placement",
    doc: "Chip and card opacity.",
  },
  card: {
    kind: "number",
    min: 0,
    max: 1,
    default: 1,
    group: "Card",
    doc: "Card (stats, name and frame rate) opacity.",
  },
  rate: {
    kind: "number",
    min: 0,
    max: 1,
    default: 1,
    group: "Card",
    doc: "Frame-rate opacity. A chip's `note` replaces its stats line as the rate shows.",
  },
};
const SHOT_KEY_TABLES = { camera: FILM_KEYS, ring: LINEUP_RING_KEYS, view: LINEUP_VIEW_KEYS };

// A key's declared default (undefined when the runtime derives it).
function keyDefault(table, name) {
  if (!Object.hasOwn(table, name)) throw Error("Undeclared shot key " + name);
  const value = table[name].default;
  return Array.isArray(value) ? value.slice() : value;
}

// Check one key object against a table. `where` names it in errors.
function checkShotKey(table, key, where) {
  for (const [name, value] of Object.entries(key)) {
    const spec = table[name];
    if (!spec)
      throw Error(where + " has unknown key " + name + ". Known: " + Object.keys(table).join(", "));
    const bad = (message) => {
      throw Error(where + " " + name + " " + message);
    };
    if (spec.kind === "number") {
      if (!Number.isFinite(value)) bad("must be a number");
      const low = spec.above ?? spec.min,
        high = spec.max;
      const range =
        (low === undefined ? "" : (spec.above !== undefined ? "above " : "from ") + low) +
        (high === undefined ? "" : (low === undefined ? "up to " : " to ") + high);
      if (
        (spec.above !== undefined && value <= spec.above) ||
        (spec.min !== undefined && value < spec.min) ||
        (high !== undefined && value > high)
      )
        bad("must be " + range);
    } else if (spec.kind === "vec3") {
      if (!Array.isArray(value) || value.length !== 3 || !value.every(Number.isFinite))
        bad("must be [x, y, z]");
    } else if (spec.kind === "stages") {
      if (!Array.isArray(value) || value.length !== 7 || !value.every(Number.isFinite))
        bad("needs seven stage values");
    } else if (spec.kind === "flag") {
      if (typeof value !== "boolean") bad("must be true or false");
    } else if (spec.kind === "string") {
      if (typeof value !== "string" || !value) bad("must be a string");
    } else if (spec.kind === "mode") {
      const modes = spec.modes ?? Object.keys(VIEWER_MODES);
      if (!modes.includes(value))
        bad("must be one of " + modes.join(", ") + " (got " + value + ")");
    }
  }
  if ("dissolve" in key && !("mode" in key))
    throw Error(where + " dissolve needs a mode on the same key");
}

// The generated reference (docs/architecture/shot-keys.md).
function shotKeyReference() {
  const cell = (s) => String(s).replaceAll("|", "\\|");
  const range = (s) =>
    s.kind !== "number"
      ? s.kind === "mode"
        ? (s.modes ?? ["any viewer mode"]).join(", ")
        : s.kind
      : [
          s.above !== undefined ? "> " + s.above : s.min !== undefined ? "≥ " + s.min : "",
          s.max !== undefined ? "≤ " + s.max : "",
        ]
          .filter(Boolean)
          .join(", ") || "any";
  const table = (title, keys) => {
    const rows = Object.entries(keys).map(
      ([name, s]) =>
        "| `" +
        name +
        "` | " +
        (s.group ?? "") +
        " | " +
        cell(range(s)) +
        (s.unit ? " " + cell(s.unit) : "") +
        " | " +
        (s.default === undefined ? "" : "`" + JSON.stringify(s.default) + "`") +
        " | " +
        cell(s.doc) +
        (s.step ? " Holds until the next key that sets it." : "") +
        " |",
    );
    return [
      "## " + title,
      "",
      "| Key | Group | Range | Default | Meaning |",
      "|---|---|---|---|---|",
      ...rows,
      "",
    ].join("\n");
  };
  return [
    "# Shot keys",
    "",
    "Generated from [shot-keys.js](../../tools/viewer/shot-keys.js) by `node tools/film/keys.mjs --write`. Do not edit by hand.",
    "",
    "Every value a shot sets on the camera or the renderer. Each value interpolates across only the keys that set it;",
    "an unset value takes its default. A shot with an unknown key or an out-of-range value fails to build.",
    "",
    table("Film camera keys (`camera`)", FILM_KEYS),
    table("Lineup ring keys (`ring`)", LINEUP_RING_KEYS),
    table("Lineup chip view keys (`views.<chip>`)", LINEUP_VIEW_KEYS),
  ].join("\n");
}
