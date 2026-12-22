"use strict";

// A physical bundle is the viewer ZIP a physical target publishes: one routed
// DEF and the LEFs it was routed against, in stack order. The same reader runs
// in the browser (DecompressionStream) and in Node (zlib), so the app opens the
// ZIP directly and the offline compilers need no unzip executable.

// Central-directory entries of a ZIP held in memory. Sizes come from the
// central directory, so streamed archives with data descriptors also work.
function zipEntries(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let end = -1;
  for (let i = bytes.length - 22; i >= Math.max(0, bytes.length - 22 - 0xffff); --i) {
    if (view.getUint32(i, true) === 0x06054b50) {
      end = i;
      break;
    }
  }
  if (end < 0) throw Error("Not a ZIP archive");
  const count = view.getUint16(end + 10, true);
  let at = view.getUint32(end + 16, true);
  const entries = [];
  const decoder = new TextDecoder();
  for (let n = 0; n < count; ++n) {
    if (view.getUint32(at, true) !== 0x02014b50) throw Error("Corrupt ZIP central directory");
    const flags = view.getUint16(at + 8, true),
      method = view.getUint16(at + 10, true);
    const compressed = view.getUint32(at + 20, true),
      size = view.getUint32(at + 24, true);
    const nameLength = view.getUint16(at + 28, true),
      extra = view.getUint16(at + 30, true);
    const comment = view.getUint16(at + 32, true),
      local = view.getUint32(at + 42, true);
    const name = decoder.decode(bytes.subarray(at + 46, at + 46 + nameLength));
    at += 46 + nameLength + extra + comment;
    if (name.endsWith("/")) continue;
    if (flags & 1) throw Error("Encrypted ZIP entry: " + name);
    if (method !== 0 && method !== 8) throw Error("Unsupported ZIP compression for " + name);
    if (view.getUint32(local, true) !== 0x04034b50) throw Error("Corrupt ZIP entry: " + name);
    const start = local + 30 + view.getUint16(local + 26, true) + view.getUint16(local + 28, true);
    entries.push({ name, method, size, data: bytes.subarray(start, start + compressed) });
  }
  return entries;
}

// One DEF and at least one LEF, in archive order.
function bundleFiles(names) {
  const base = (name) => name.slice(name.lastIndexOf("/") + 1);
  const defs = names.filter((n) => /\.def$/i.test(n));
  const lefs = names.filter((n) => /\.t?lef$/i.test(n));
  if (defs.length !== 1 || !lefs.length)
    throw Error("Expected one DEF and its LEFs in the physical bundle");
  for (const name of [...defs, ...lefs]) {
    if (!/^[\w.-]+$/.test(base(name)) || name.split("/").includes(".."))
      throw Error("Unsupported bundle entry: " + name);
  }
  return { def: defs[0], lefs };
}

// Browser: a File, Blob, Response or ArrayBuffer holding the bundle ZIP.
async function openBundle(source) {
  const buffer = source instanceof ArrayBuffer ? source : await source.arrayBuffer();
  const bytes = new Uint8Array(buffer);
  const entries = zipEntries(bytes);
  const files = bundleFiles(entries.map((e) => e.name));
  const text = async (entry) => {
    if (entry.method === 0) return new TextDecoder().decode(entry.data);
    const stream = new Blob([entry.data])
      .stream()
      .pipeThrough(new DecompressionStream("deflate-raw"));
    return new Response(stream).text();
  };
  const byName = new Map(entries.map((e) => [e.name, e]));
  const [def, ...libraries] = await Promise.all(
    [files.def, ...files.lefs].map((name) => text(byName.get(name))),
  );
  return { def, libraries, names: [files.def, ...files.lefs], bytes };
}

// Browser: a gzip-compressed, base64 JSON blob embedded in the page.
async function unpackEmbedded(id) {
  const text = document.getElementById(id).textContent.trim();
  const bytes = Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
  return new Response(
    new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip")),
  ).json();
}

async function sha256Hex(bytes) {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}
