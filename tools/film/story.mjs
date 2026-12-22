// Voice-over beats for a scripted shot. Lines are never drawn on screen; they
// set the pacing. A shot script places its moves and callouts relative to the
// lines, so a new read only needs new timing:
//
//   const vo = voiceOver({ timing });                 // timing: { id: { start, end } } or undefined
//   vo.line("chip", "This is my base RD32I chip", 1.2);
//   vo.line("arch", "It is a five-stage ...", vo.end("chip") + 1.4);
//   shot.move(mark, vo.start("arch") - shot.now);
//
// Until a line has measured timing its length is estimated from its spoken
// words at a narration pace. Once the voice-over is recorded, write each
// line's start and end in seconds to a timing file ({ id: { start, end } })
// and rerun the shot script. The shot records every line in `voiceover`
// (never drawn, no audio) so review.mjs can show the plan.
import { readFile } from "node:fs/promises";

// Spoken words in a line: hyphenated parts count separately, and a token that
// mixes letters and digits ("RD32I") is read run by run, with capitals spelled.
export function spokenWords(text) {
  let words = 0;
  for (const token of text.split(/[\s—–]+/).filter(Boolean)) {
    for (const part of token.split("-").filter(Boolean)) {
      const runs = part.match(/[A-Z]?[a-z']+|[A-Z]+|\d+/g) ?? [];
      for (const run of runs) words += /^[A-Z]{2,}$/.test(run) && runs.length > 1 ? run.length : 1;
    }
  }
  return words;
}

export async function readTiming(file) {
  if (!file) return undefined;
  const timing = JSON.parse(await readFile(file, "utf8"));
  for (const [id, t] of Object.entries(timing))
    if (!(Number.isFinite(t.start) && Number.isFinite(t.end) && t.end > t.start))
      throw Error(`Timing for ${id} needs start < end`);
  return timing;
}

export function voiceOver({ timing, wordsPerSecond = 2.8, tail = 0.25 } = {}) {
  const lines = new Map();
  const get = (id) => {
    const line = lines.get(id);
    if (!line) throw Error("No voice-over line " + id);
    return line;
  };
  return {
    // Plan a line to start at `at` seconds; measured timing wins.
    line(id, text, at) {
      if (lines.has(id)) throw Error("Duplicate voice-over line " + id);
      const words = spokenWords(text);
      const measured = timing?.[id];
      const start = measured?.start ?? at;
      const end = measured?.end ?? start + words / wordsPerSecond + tail;
      lines.set(id, {
        id,
        text,
        start: +start.toFixed(3),
        end: +end.toFixed(3),
        words,
        measured: !!measured,
      });
      return this;
    },
    start: (id) => get(id).start,
    end: (id) => get(id).end,
    length: (id) => get(id).end - get(id).start,
    list: () => [...lines.values()],
    unused: () => Object.keys(timing ?? {}).filter((id) => !lines.has(id)),
  };
}
