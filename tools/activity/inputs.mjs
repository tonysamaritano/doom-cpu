import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { resolve } from "node:path";

export function readBundle(bundle) {
  const entries = execFileSync("unzip", ["-Z1", resolve(bundle)], { encoding: "utf8" }).trim().split("\n");
  const defs = entries.filter(f => f.endsWith(".def"));
  const lefs = entries.filter(f => f.endsWith(".lef"));
  if (defs.length !== 1 || !lefs.length) throw Error("Expected one DEF and its LEFs");
  function extract(name) {
    if (!/^[\w./-]+$/.test(name) || name.startsWith("-")) throw Error("Unsupported bundle entry: " + name);
    return execFileSync("unzip", ["-p", resolve(bundle), name], { encoding: "utf8", maxBuffer: 512 * 1024 ** 2 });
  }
  return { def: extract(defs[0]), libraries: lefs.map(extract) };
}

export async function digest(path) {
  const hash = createHash("sha256");
  for await (const chunk of createReadStream(path)) hash.update(chunk);
  return hash.digest("hex");
}
