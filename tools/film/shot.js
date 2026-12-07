// Shared by the packager and the director's live shot reload.
function resolveFilmShot(defaults, shot, activity) {
  const object = v => v !== null && typeof v === "object" && !Array.isArray(v);
  function merge(base, override) {
    if (!object(base) || !object(override)) return override;
    return Object.fromEntries([...new Set([...Object.keys(base), ...Object.keys(override)])]
      .map(key => [key, Object.hasOwn(override, key) ? merge(base[key], override[key]) : base[key]]));
  }
  const edit = merge(defaults, shot);
  if (activity.format !== "doom-cpu.film-activity.v3" ||
      edit.trace?.from !== activity.from || edit.trace?.to !== activity.to)
    throw Error("Shot needs a different activity bake. Rebuild its film target.");
  for (const key of ["width", "height", "fps"])
    if (!Number.isSafeInteger(edit[key]) || edit[key] <= 0) throw Error("Invalid shot " + key);
  if (!Number.isFinite(edit.duration) || Math.round(edit.duration * edit.fps) < 1)
    throw Error("Invalid shot duration");
  const validWrite = write => write && [write.pc, write.rd, write.data].every(Number.isSafeInteger);
  const matchesWrite = (r, write) => r.write === 1 &&
    r.pc === write.pc && r.rd === write.rd && r.data === write.data;
  if (Object.hasOwn(edit, "requiredWrite")) {
    const write = edit.requiredWrite;
    if (!validWrite(write) || !Number.isSafeInteger(write.at) || write.at < 0 || write.at > activity.to - activity.from)
      throw Error("Invalid requiredWrite for this bake");
    if (!activity.retirements.some(r => r.at === write.at && matchesWrite(r, write)))
      throw Error("Missing required committed write at trace tick " + write.at);
  }
  if (!Array.isArray(edit.time) || !edit.time.length) throw Error("Missing time keys");
  edit.time = edit.time.map(([second, cue]) => {
    if (typeof cue === "number") return [second, cue];
    const write = cue?.firstWrite;
    if (!validWrite(write)) throw Error("Invalid firstWrite cue at " + second + " s");
    const match = activity.retirements.find(r => r.at >= 0 && matchesWrite(r, write));
    if (!match) throw Error("Missing committed write for film cue at " + second + " s");
    return [second, match.at];
  });
  if (edit.time.some(([t, tick], i) =>
    !Number.isFinite(t) || !Number.isFinite(tick) || tick < 0 || tick > activity.to - activity.from ||
    (i && t <= edit.time[i-1][0]))) throw Error("Invalid time keys for this bake");
  if (!Array.isArray(edit.camera) || !edit.camera.length || edit.camera.some((key, i) =>
    !Number.isFinite(key.t) || (i && key.t <= edit.camera[i-1].t))) throw Error("Invalid camera key times");
  for (const name of ["pos", "look"]) {
    const keys = edit.camera.filter(k => name in k);
    if (!keys.length || keys.some(k => !Array.isArray(k[name]) || k[name].length !== 3 ||
        !k[name].every(Number.isFinite))) throw Error("Invalid camera " + name);
  }
  for (const name of ["focus", "lift"])
    if (edit.camera.some(k => name in k && (!Array.isArray(k[name]) || k[name].length !== 7 ||
        !k[name].every(Number.isFinite)))) throw Error("Camera " + name + " needs seven stage values");
  if ((edit.strip || edit.labels?.length) && !activity.pipeline) throw Error("Bake has no pipeline occupancy");
  if (edit.labels?.some(l => !Number.isInteger(l.stage) || l.stage < 0 || l.stage > 6)) throw Error("Invalid label stage");
  if (edit.readouts && ["clk", "reset", "retire_valid", "retire_pc", "wb_write", "wb_rd", "wb_data", "imem_req_addr"]
    .some(name => activity.readouts[name]?.initial == null)) throw Error("Missing architectural readouts");
  return edit;
}
function filmTickAt(keys, t) {
  const i = keys.findLastIndex(k => k[0] <= t);
  if (i < 0) return keys[0][1];
  if (i >= keys.length - 1) return keys.at(-1)[1];
  const [t0, k0] = keys[i], [t1, k1] = keys[i + 1];
  return k0 + (k1 - k0) * (t - t0) / (t1 - t0);
}

if (typeof module !== "undefined") module.exports = { resolveFilmShot, filmTickAt };
