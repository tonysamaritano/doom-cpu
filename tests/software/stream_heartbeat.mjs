// Use the desktop page with no timer callbacks, as in a throttled tab.
// Only complete pictures reaching the active player may renew the lease.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const html = readFileSync(new URL("../../src/doom-stream/viewer.html", import.meta.url), "utf8");
const page = html.split("<script>")[1].split("</script>")[0];
const element = {
  classList: { toggle() {} },
  style: { setProperty() {} },
  getContext: () => ({
    createImageData: (w, h) => ({ data: new Uint8ClampedArray(w * h * 4) }),
    putImageData() {},
  }),
};
let socket;
const sent = [];
let now = 0;
runInNewContext(page, {
  document: { body: element, querySelector: () => element, addEventListener() {} },
  window: { addEventListener() {} },
  location: { pathname: "/" },
  performance: { now: () => now },
  setInterval() {},
  WebSocket: class {
    static OPEN = 1;
    readyState = 1;
    bufferedAmount = 0;
    constructor() {
      socket = this;
    }
    send(bytes) {
      sent.push(Buffer.from(bytes));
    }
  },
});

const frame = new ArrayBuffer(64516);
const receive = (data) => socket.onmessage({ data });
receive("live");
assert.equal(sent.length, 1);
now += 500;
receive(new ArrayBuffer(1));
assert.equal(sent.length, 1);
receive(frame);
assert.equal(sent.length, 2, "A live picture must renew input when the timer stalls");
now += 20;
receive(frame);
assert.equal(sent.length, 2, "High frame rates must not flood the control socket");
receive("watch");
now += 500;
receive(frame);
assert.equal(sent.length, 2);
assert.deepEqual(sent[1], Buffer.alloc(12));
