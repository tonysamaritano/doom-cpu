// Exercise the compiler from ZIP + VCD through the exact player model.
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { mkdtempSync, writeFileSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const root = mkdtempSync(join(tmpdir(), "activity-test-"));
try {
  const lef = `LAYER m1
 TYPE ROUTING ;
 WIDTH 0.1 ;
END m1
MACRO INV
 SIZE 1 BY 1 ;
 PIN Z
  DIRECTION OUTPUT ;
 END Z
END INV`;
  const def = `DESIGN demo ;
UNITS DISTANCE MICRONS 1000 ;
DIEAREA ( 0 0 ) ( 10000 10000 ) ;
COMPONENTS 1 ;
- u1 INV + PLACED ( 1000 2000 ) N ;
END COMPONENTS
NETS 3 ;
- bus[2] ( u1 Z ) + ROUTED m1 ( 1000 2000 ) ( * 7000 ) ;
- local\\[1\\] ( u1 Z ) + ROUTED m1 ( 3000 1000 ) ( 4000 * ) ;
- local\\[0\\] ( u1 Z ) + ROUTED m1 ( 4000 1000 ) ( 5000 * ) ;
END NETS
END DESIGN`;
  const vcd = `$timescale
10 ps
$end
$scope module top $end
$var wire 2 ! bus [2:3] $end
$var wire 1 " local[1] $end
$var wire 1 # local[0] $end
$upscope $end
$enddefinitions $end
$dumpvars
bx !
0"
0#
$end
#4
b10 !
1"
z#
#12
b1 !
`;
  const edit = { design: "demo", scope: "top", fps: 24, shots: [
    { title: "Transfer", frames: 3, from: 0, to: 12, signals: ["bus", "local[1:0]"] }
  ] };
  for (const [file, text] of Object.entries({ "layout.def": def, "tech.lef": lef, "data.vcd": vcd,
    "edit.json": JSON.stringify(edit) })) writeFileSync(join(root, file), text);
  execFileSync(process.argv[2] || "cmake", ["-E", "tar", "cf", "layout.zip", "--format=zip", "--",
    "layout.def", "tech.lef"], { cwd: root });
  const args = [fileURLToPath(new URL("../../tools/activity/compose.mjs", import.meta.url)),
    "layout.zip", "data.vcd", "edit.json", "player.html"];
  execFileSync(process.execPath, args, { cwd: root });
  const html = readFileSync(join(root, "player.html"), "utf8");
  const model = JSON.parse(html.match(/type="application\/json">(.*?)<\/script>/s)[1]);
  assert.equal(model.timescale, "10ps");
  const [bus, local] = model.channels;
  assert.deepEqual(bus.events, [[0, "xx"], [4, "10"], [12, "01"]]);
  assert.deepEqual(bus.bits.map(b => [b.key, b.offset]), [["bus[2]", 0]]);
  assert.deepEqual(bus.bits[0].terminals, [["u1/Z", 1.5, 2.5, "source"]]);
  assert.deepEqual(bus.bits[0].segments, [[1, 1, 2, 1, 7, 0.1]]);
  assert.deepEqual(local.events, [[0, "00"], [4, "1z"]]);
  assert.equal(local.bits.length, 2);
  if (process.argv.includes("--video")) {
    const viewer = new URL("../../tools/html/", import.meta.url);
    const document = readFileSync(new URL("index.html", viewer), "utf8");
    const inputs = JSON.stringify({ def, lef, html }).replaceAll("<", "\\u003c");
    const smoke = `<script>addEventListener("load", async () => {
      try {
        const { def, lef, html } = ${inputs};
        function choose(id, name, data) {
          const target = window.document.getElementById(id);
          const files = new DataTransfer();
          files.items.add(new File([data], name));
          target.files = files.files;
          target.dispatchEvent(new Event("change"));
        }
        async function waitFor(condition) {
          for (let i = 0; i < 100; i++) {
            if (condition()) return;
            await new Promise(done => setTimeout(done, 25));
          }
          throw Error(window.document.getElementById("message").value || "timed out");
        }
        const el = id => window.document.getElementById(id);
        choose("defFile","layout.def",def);
        choose("lefFiles","tech.lef",lef);
        el("loader").requestSubmit();
        await waitFor(() => el("viewport").querySelector("canvas"));
        choose("activityFile","clip.html",html);
        await waitFor(() => !el("activityControls").hidden);
        el("activityFrame").value = 2;
        el("activityFrame").dispatchEvent(new Event("input"));
        if (!el("activityStatus").textContent.includes("tick 12")) throw Error("wrong frame");
        choose("activityFile","bad.html",html.replace(/"def":"[a-f0-9]{64}"/, '"def":"wrong"'));
        await waitFor(() => el("activityStatus").textContent.includes("different DEF"));
        if (el("activityControls").hidden) throw Error("lost working layout");
        window.document.body.dataset.smoke = "passed";
      } catch (error) { window.document.body.dataset.smoke = error.message; }
    });</script>`;
    const testPage = join(root, "viewer-test.html");
    writeFileSync(testPage, document.replace("<head>", '<head><base href="' + viewer.href + '">')
      .replace("</body>", () => smoke + "</body>"));
    const chrome = process.env.CHROME || (process.platform === "darwin" ?
      "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" : "chromium");
    const dom = execFileSync(chrome, ["--headless", "--use-angle=swiftshader", "--enable-unsafe-swiftshader",
      "--user-data-dir=" + join(root, "profile"), "--virtual-time-budget=6000", "--dump-dom", testPage],
      { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"], maxBuffer: 12*1024*1024 });
    assert.equal(dom.match(/<body data-smoke="([^"]*)"/)?.[1], "passed");
    const cutTest = `<script>
      (async () => {
        try {
          let saved;
          URL.createObjectURL = blob => { saved = blob; return "about:blank"; };
          HTMLAnchorElement.prototype.click = () => {};
          document.querySelector("#forward").click();
          document.querySelector("#mark").click();
          document.querySelector("#forward").click();
          document.querySelector("#append").click();
          document.querySelector("#save").click();
          const cut = JSON.parse(await saved.text());
          document.body.dataset.cut = JSON.stringify(cut.shots[0].ticks);
        } catch (error) { document.body.dataset.cut = error.message; }
      })();
    </script>`;
    const cutPage = join(root, "cut-test.html");
    writeFileSync(cutPage, html.replace("</html>", () => cutTest + "</html>"));
    const edited = execFileSync(chrome, ["--headless", "--disable-gpu", "--user-data-dir=" + join(root, "profile"),
      "--virtual-time-budget=3000", "--dump-dom", cutPage], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
    assert.equal(edited.match(/<body data-cut="([^"]*)"/)?.[1], "[6,12]");
    const exporter = fileURLToPath(new URL("../../tools/activity/export.mjs", import.meta.url));
    execFileSync(process.execPath, [exporter, "player.html", "test.mp4"], { cwd: root });
    const probe = JSON.parse(execFileSync("ffprobe", ["-v", "error", "-show_streams", "-of", "json", "test.mp4"],
      { cwd: root, encoding: "utf8" })).streams[0];
    assert.deepEqual([probe.codec_name, probe.width, probe.height, probe.nb_frames], ["h264", 1920, 1080, "3"]);
  }
  writeFileSync(join(root, "edit.json"), JSON.stringify({ ...edit, sha256: { vcd: "wrong" } }));
  assert.match(spawnSync(process.execPath, args, { cwd: root, encoding: "utf8" }).stderr, /digest mismatch/);
  assert.equal(readFileSync(join(root, "player.html"), "utf8"), html);
  writeFileSync(join(root, "edit.json"), JSON.stringify({ ...edit, scope: "other" }));
  assert.match(spawnSync(process.execPath, args, { cwd: root, encoding: "utf8" }).stderr, /No trace values|Missing scalar/);
} finally { rmSync(root, { recursive: true, force: true }); }
