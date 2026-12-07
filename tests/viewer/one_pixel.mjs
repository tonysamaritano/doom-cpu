import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdir, mkdtemp, readFile, rename, rm } from "node:fs/promises";
import { dirname, join } from "node:path";
import { createInterface } from "node:readline";
import { readTrace } from "../../tools/activity/trace.mjs";

const [interpreter, rom, snapshot, replayLog, vcd, frameOut] = process.argv.slice(2);
if (!frameOut)
  throw Error("usage: one_pixel.mjs INTERPRETER ROM SNAPSHOT REPLAY_LOG VCD FRAME_OUT");

const snapshotStep = 893117952;
const storeStep = 893118024;
const displayStep = 897589879;
const frameIndex = 174;
const replayCycles = [198, 200];
const resumePc = 0x1674;
const storePc = 0x16a0;
const address = 0x1005fe1c;
const data = 0xfffaff1a;
const x = 160, y = 122;
const hex = value => "0x" + value.toString(16).padStart(8, "0");

async function verifyReplay() {
  const state = await readFile(snapshot);
  assert.equal(state.toString("ascii", 0, 8), "RDSNAP1\0", "snapshot magic");
  assert.equal(state.readUInt32LE(8), resumePc, "snapshot PC");
  assert.equal(state.length, 148 + state.readUInt32LE(144), "snapshot SRAM size");

  const log = await readFile(replayLog, "utf8");
  const writes = [...log.matchAll(new RegExp(
    `^store cycle=(\\d+) address=${hex(address)} mask=f data=${hex(data)}$`, "gm"
  ))];
  assert.equal(writes.length, 1, "mapped replay must log one matching full-word store");
  const storeCycle = Number(writes[0][1]);
  const retirements = [...log.matchAll(/^retire cycle=(\d+) pc=(0x[\da-f]+)\b/gm)];
  const first = retirements.findIndex(event => Number(event[2]) === resumePc);
  const last = retirements.findIndex(event => Number(event[1]) > storeCycle);
  assert.ok(first >= 0 && last >= first, "mapped replay must retire the palette loop");
  assert.equal(Number(retirements[last][2]), storePc, "next retirement after store");
  assert.equal(last - first + 1, storeStep - snapshotStep, "retirements from the snapshot through the store");
  const retireCycle = Number(retirements[last][1]);
  assert.deepEqual([storeCycle, retireCycle], replayCycles, "replay cycles");

  const request = {
    clk: 0, reset: 0, dmem_req_valid: 1, dmem_req_ready: 1, dmem_req_write: 1,
    dmem_req_addr: address, dmem_req_mask: 15, dmem_req_data: data
  };
  const retirement = { clk: 0, retire_valid: 1, wb_write: 0, retire_pc: storePc };
  const pins = new Set([...Object.keys(request), ...Object.keys(retirement)]);
  // The replay dumps the inputs before each rising edge, at tick 2 * cycle.
  const { channels } = await readTrace(vcd, "TOP", pins, 2 * retireCycle + 1);
  function checkPins(cycle, expected) {
    const tick = 2 * cycle;
    for (const [name, value] of Object.entries({ ...expected, clk: 0 })) {
      const bits = channels.get(name).events.findLast(([time]) => time <= tick)?.[1];
      assert.equal(Number("0b" + bits), value, `mapped VCD cycle ${cycle} ${name}`);
    }
    const edge = channels.get("clk").events.findLast(([time]) => time <= tick + 1);
    assert.deepEqual(edge, [tick + 1, "1"], `mapped VCD rising edge at cycle ${cycle}`);
  }
  checkPins(storeCycle, request);
  checkPins(retireCycle, retirement);
}

async function verifyInterpreter(frame) {
  const simulator = spawn(interpreter, [
    "--profile", "rd32im-doom", "--max-steps", String(displayStep),
    "--watch", `${address.toString(16)}:4`, "--frame-out", frame, rom
  ], { stdio: ["ignore", "ignore", "pipe"] });
  const closed = once(simulator, "close");
  const lines = createInterface({ input: simulator.stderr, crlfDelay: Infinity });
  const expectedWatch = `WATCH frame=${frameIndex} step=${storeStep} pc=${hex(storePc)} address=${hex(address)} width=4 value=${hex(data)}`;
  const expectedFrame = `FRAME ${frameIndex + 1} step=${displayStep}`;
  let watchCount = 0, frameCount = 0, watchRegisters, pendingRegisters = false;
  let diagnostic = "";
  for await (const line of lines) {
    if (pendingRegisters) watchRegisters = line;
    pendingRegisters = line === expectedWatch;
    if (pendingRegisters) ++watchCount;
    if (line === expectedFrame) ++frameCount;
    if (!line.startsWith("WATCH ")) diagnostic = line;
  }
  const [exit, signal] = await closed;
  assert.equal(exit, 0, `interpreter exited with ${exit ?? signal}: ${diagnostic}`);
  assert.equal(watchCount, 1, `missing interpreter event: ${expectedWatch}`);
  assert.match(watchRegisters, new RegExp(`^WATCH regs .*\\br7=${hex(x)}\\b.*\\br25=${hex(y)}\\b`),
    "palette loop column and row");
  assert.equal(frameCount, 1, `missing frame boundary: ${expectedFrame}`);
  assert.equal(diagnostic, `${frameIndex + 1} complete SPI LCD frames`, "interpreter frame count");
}

function rgb565(word) {
  const r = (word >> 11) & 31, g = (word >> 5) & 63, b = word & 31;
  return [(r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)];
}

await verifyReplay();
await mkdir(dirname(frameOut), { recursive: true });
const temp = await mkdtemp(join(dirname(frameOut), ".verify-one-pixel-"));
try {
  const frame = join(temp, "frame.ppm");
  await verifyInterpreter(frame);
  const image = await readFile(frame);
  const width = 320, height = 200;
  const header = Buffer.from(`P6\n${width} ${height}\n255\n`);
  assert.ok(image.subarray(0, header.length).equals(header), "LCD PPM header");
  assert.equal(image.length, header.length + 3 * width * height, "LCD PPM length");
  const offset = header.length + 3 * (y * width + x);
  const colors = [...rgb565(data & 0xffff), ...rgb565(data >>> 16)];
  assert.deepEqual([...image.subarray(offset, offset + 6)], colors, "LCD pixels from the little-endian store");
  await rename(frame, frameOut);
} finally {
  await rm(temp, { recursive: true, force: true });
}
console.log(`Verified snapshot step ${snapshotStep}, store step ${storeStep} at ${hex(storePc)}, mapped cycles ${replayCycles.join("/")}, and frame ${frameIndex} pixels (${x},${y}) and (${x + 1},${y})`);
