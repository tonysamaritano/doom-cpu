// Stream a digital VCD. Retain transitions only for signals in the edit.
import { createReadStream } from "node:fs";
import { createInterface } from "node:readline";

export async function readTrace(path, scope, names, lastTick = Infinity) {
  const channels = new Map();
  const requested = new Set(names);
  const slices = new Map();
  // Synthesis often splits a vector into independently named scalar nets.
  for (const name of names) {
    const m = /^(.+)\[(\d+):(\d+)\]$/.exec(name);
    if (!m) continue;
    const left = Number(m[2]),
      right = Number(m[3]);
    const width = Math.abs(left - right) + 1;
    if (!Number.isSafeInteger(width) || width > 65536) throw Error("Invalid slice " + name);
    const keys = Array.from(
      { length: width },
      (_, i) => m[1] + "[" + (left + i * Math.sign(right - left)) + "]",
    );
    slices.set(name, keys);
    keys.forEach((key) => requested.add(key));
  }
  const { timescale, end } = await scanVcd(
    path,
    scope,
    lastTick,
    (channel) => {
      if (!requested.has(channel.name)) return false;
      if (channels.has(channel.name)) throw Error("Ambiguous VCD declaration: " + channel.name);
      channels.set(channel.name, channel);
      return true;
    },
    (channel, time, value) => {
      const prev = channel.events.at(-1);
      if (prev?.[0] === time) prev[1] = value;
      else if (prev?.[1] !== value) channel.events.push([time, value]);
    },
  );
  for (const [name, keys] of slices) {
    if (channels.has(name)) continue;
    const changes = new Map();
    keys.forEach((key, i) => {
      const bit = channels.get(key);
      if (!bit?.events.length || bit.width !== 1) throw Error("Missing scalar VCD member: " + key);
      for (const [t, value] of bit.events) {
        if (!changes.has(t)) changes.set(t, []);
        changes.get(t).push([i, value]);
      }
    });
    const current = keys.map(() => "x");
    const events = [...changes.keys()]
      .sort((a, b) => a - b)
      .map((t) => {
        for (const [i, value] of changes.get(t)) current[i] = value;
        return [t, current.join("")];
      });
    channels.set(name, { name, width: keys.length, keys, events });
  }
  for (const key of channels.keys()) if (!names.has(key)) channels.delete(key);
  for (const name of names) {
    if (!channels.get(name)?.events.length)
      throw Error("No trace values for " + scope + "." + name);
  }
  return { channels, timescale, end };
}

export async function scanVcd(path, scope, lastTick, declare, change) {
  const byId = new Map();
  const hierarchy = [];
  const multipleScopes = typeof scope !== "string";
  let time = 0,
    header = true,
    directive = "",
    timescale;
  const input = createReadStream(path);
  const lines = createInterface({ input, crlfDelay: Infinity });
  try {
    for await (const row of lines) {
      const line = row.trim();
      if (header) {
        directive += " " + line;
        let end;
        while ((end = directive.search(/\s\$end(?=\s|$)/)) >= 0) {
          const [command, ...args] = directive.slice(0, end).trim().split(/\s+/);
          directive = directive.slice(end + 5);
          if (command === "$scope") hierarchy.push(args[1]);
          if (command === "$upscope") hierarchy.pop();
          if (command === "$timescale") timescale = args.join("");
          if (command === "$enddefinitions") header = false;
          if (command !== "$var") continue;
          const channelScope = hierarchy.join(".");
          if (multipleScopes ? !scope.has(channelScope) : channelScope !== scope) continue;
          const [, widthText, id, ref, range] = args;
          const name = ref.replace(/^\\/, "");
          const width = Number(widthText);
          const limits = range?.match(/^\[(-?\d+)(?::(-?\d+))?\]$/);
          const left = limits ? Number(limits[1]) : width - 1;
          const right = limits ? Number(limits[2] ?? limits[1]) : 0;
          if (!Number.isSafeInteger(width) || width < 1 || Math.abs(left - right) + 1 !== width)
            throw Error("Ambiguous or invalid VCD declaration: " + name);
          const channel = { name, width, left, right, events: [] };
          if (multipleScopes) channel.scope = channelScope;
          if (width === 1 && limits && !name.endsWith("]"))
            channel.keys = [name + "[" + left + "]"];
          if (!declare(channel)) continue;
          if (!byId.has(id)) byId.set(id, []);
          byId.get(id).push(channel);
        }
        continue;
      }
      if (line.startsWith("#")) {
        const next = Number(line.slice(1));
        if (!Number.isSafeInteger(next) || next < time)
          throw Error("Invalid VCD timestamp: " + line);
        time = next;
        if (time > lastTick) break;
        continue;
      }
      if (!line || line.startsWith("$")) continue;
      const vector = /^[bB]([01xXzZ]+)\s+(\S+)$/.exec(line);
      const id = vector ? vector[2] : line.slice(1);
      const selected = byId.get(id);
      if (!selected) continue;
      const raw = (vector ? vector[1] : line[0]).toLowerCase();
      if (!/^[01xz]+$/.test(raw)) throw Error("Unsupported VCD change for " + id);
      for (const channel of selected) {
        if (raw.length > channel.width) throw Error("VCD value exceeds width of " + channel.name);
        const value = raw.padStart(channel.width, /^[xz]/.test(raw) ? raw[0] : "0");
        change(channel, time, value);
      }
    }
  } finally {
    lines.close();
    input.destroy();
  }
  if (header || !timescale) throw Error("Incomplete VCD header or missing timescale");
  return { timescale, end: time };
}
