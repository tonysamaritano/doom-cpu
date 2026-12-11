// Print, write or check the shot-key reference generated from
// tools/viewer/shot-keys.js: every key a shot can set on the camera and the
// renderer, with its range, default and meaning.
//
//   node tools/film/keys.mjs            print it
//   node tools/film/keys.mjs --write    rewrite docs/architecture/shot-keys.md
//   node tools/film/keys.mjs --check    fail if that file is stale
import { readFile, writeFile } from "node:fs/promises";
import viewer from "../viewer/node.cjs";

const doc = new URL("../../docs/architecture/shot-keys.md", import.meta.url);
const text = viewer.shotKeyReference() + "\n";
const mode = process.argv[2];
if (mode === "--write") await writeFile(doc, text);
else if (mode === "--check") {
  if ((await readFile(doc, "utf8").catch(() => "")) !== text)
    throw Error("docs/architecture/shot-keys.md is stale: run node tools/film/keys.mjs --write");
} else process.stdout.write(text);
