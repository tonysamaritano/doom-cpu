import { randomUUID } from "node:crypto";
import { writeFile, rename, rm } from "node:fs/promises";
import viewer from "./node.cjs";

const [bundle, output] = process.argv.slice(2);
if (!output) throw Error("Usage: node anchors.mjs viewer.zip viewer-anchors.json");
const { def, libraries } = viewer.readBundle(bundle);
const layout = viewer.parseLayout(def, libraries, true);
const manifest = {
  design: layout.name,
  bundleSha256: await viewer.digest(bundle),
  units: "microns",
  anchors: viewer.layoutAnchors(layout),
};
const temporary = output + "." + randomUUID() + ".tmp";
try {
  await writeFile(temporary, JSON.stringify(manifest, null, 2) + "\n");
  await rename(temporary, output);
} finally {
  await rm(temporary, { force: true });
}
