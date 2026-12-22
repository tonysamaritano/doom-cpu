"use strict";

// Shared optical finish and activity palette for the interactive stack and
// films. Shots may override these values through resolveFilmShot.
const STACK_RENDER_DEFAULTS = {
  palette: {
    signal: { on: [0.04, 0.36, 0.55], level: 0.45, hot: [5.5, 2.7, 0.6], flash: 1 },
    clock: { on: [0.2, 0.22, 0.9], level: 0.3, hot: [1.2, 1.5, 5.0], flash: 0.6 },
    cell: { hot: [5.0, 2.0, 0.5], flash: 0.9 },
  },
  glow: { minTau: 0.7, rateTau: 2.0, captionTicks: 10 },
  bloom: { threshold: 0.95 },
  look: { fog: 0.006, held: [0.04, 0.36, 0.55] },
  stages: {
    names: ["Fetch", "Decode", "Execute", "Memory", "Write back", "Register file", "Other"],
    colors: [
      [0.22, 0.55, 1.0],
      [0.16, 0.95, 0.52],
      [1.0, 0.62, 0.12],
      [0.88, 0.28, 1.0],
      [1.0, 0.27, 0.22],
      [0.72, 0.76, 0.86],
      [0.32, 0.36, 0.44],
    ],
    hot: 5.0,
    wash: 1.2,
  },
};
