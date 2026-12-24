// Exercise the compiler from ZIP + VCD through the exact player model.
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { mkdtempSync, readdirSync, writeFileSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

import viewer from "../../tools/viewer/node.cjs";
const shotModule = viewer,
  nangate45 = viewer;
assert.deepEqual(nangate45.representativeFrontEnd([], 1), {
  diffusion: [],
  poly: [],
  contacts: [],
});
const front = nangate45.representativeFrontEnd(
  [
    [0.1, 0.15, 0.2, 0.45],
    [0.48, 0.15, 0.58, 0.45],
  ],
  1,
);
assert.equal(front.poly.length, 1);
assert.ok(Math.abs((front.poly[0][0] + front.poly[0][2]) / 2 - 0.34) < 1e-9);

// Stage partition: a register belongs to the stage it feeds, and logic to the
// stage whose register it computes. A gate shared at equal depth stays neutral.
{
  const { chipCorePrefix, pipelineStages, pipelineOccupancy, OTHER } =
    await import("../../tools/film/stages.mjs");
  const cells = [
    ["f0", "DFF_X1"],
    ["g1", "NAND2_X1"],
    ["f1", "DFF_X1"],
    ["g2", "INV_X1"],
    ["f2", "DFF_X1"],
  ].map(([name, master], i) => [name, master, i, 0, 1, 1.4]);
  const wires = {
    "d_pc[2]": [
      ["f0/Q", "source"],
      ["g1/A1", "cell"],
    ],
    _1_: [
      ["g1/ZN", "source"],
      ["f1/D", "cell"],
    ],
    x_valid: [
      ["f1/Q", "source"],
      ["g2/A", "cell"],
    ],
    _2_: [
      ["g2/ZN", "source"],
      ["f2/D", "cell"],
      ["g1/A2", "cell"],
    ],
    m_valid: [["f2/Q", "source"]],
  };
  const nets = Object.keys(wires).map((name) => [name, false, [[1, 0, 0, 1, 0, 0.1]], []]);
  const terminals = new Map(
    Object.entries(wires).map(([name, ends]) => [
      name,
      ends.map(([terminal, role]) => [terminal, 0, 0, role]),
    ]),
  );
  const stages = pipelineStages({ cells, nets, terminals });
  // f0 is the IF/ID register (ID); f1 the ID/EX register (EX); f2 EX/MEM (MEM).
  // g1 feeds ID/EX, so it is decode logic; g2 feeds EX/MEM and, through g1, ID/EX.
  assert.deepEqual([...stages.cells], [1, 1, 2, 2, 3]);
  assert.deepEqual([...stages.nets], [1, 1, 2, 2, 3]);
  for (const prefix of ["soc.core.", "soc.processor.core."]) {
    const chip = {
      cells,
      nets: nets.map(([name, ...rest]) => [prefix + name, ...rest]),
      terminals: new Map([...terminals].map(([name, ends]) => [prefix + name, ends])),
    };
    assert.equal(chipCorePrefix(chip), prefix);
    const grouped = pipelineStages(chip);
    assert.deepEqual(grouped.cells, stages.cells);
    assert.deepEqual(grouped.nets, stages.nets);
  }
  const sharedCells = [...cells, ["g3", "INV_X1", 5, 0, 1, 1.4]];
  const sharedNets = [...nets, ["_3_", false, [], []]];
  const sharedTerminals = new Map([
    ...terminals,
    [
      "_1_",
      [
        ["g2/ZN", 0, 0, "source"],
        ["f1/D", 0, 0, "cell"],
        ["f2/D", 0, 0, "cell"],
      ],
    ],
    [
      "_3_",
      [
        ["g3/ZN", 0, 0, "source"],
        ["g2/A", 0, 0, "cell"],
      ],
    ],
  ]);
  const shared = pipelineStages({
    cells: sharedCells,
    nets: sharedNets,
    terminals: sharedTerminals,
  });
  assert.equal(shared.cells[3], OTHER);
  assert.equal(shared.cells[5], OTHER);
  assert.equal(shared.nets.at(-1), OTHER);
  // Occupancy: a fetch at 0, its response, then EX, MEM and WB on later edges.
  // A second response that never reaches EX was stale and is not shown in ID.
  const table = {
    1: { imem_req_valid: 1, imem_req_ready: 1, imem_req_addr: 0 },
    3: { imem_rsp_valid: 1, d_pc: 0, imem_req_valid: 1, imem_req_ready: 1, imem_req_addr: 4 },
    5: { x_valid: 1, "execute.pc": 0, imem_rsp_valid: 1, d_pc: 4 },
    7: { m_valid: 1, m_pc: 0 },
    9: { "commit.valid": 1, retire_pc: 0 },
  };
  const bit = (name, tick) => {
    const row = table[tick + 1] ?? {};
    const bus = name.match(/^(.*)\[(\d+)\]$/);
    if (bus) return ((row[bus[1]] ?? 0) >>> Number(bus[2])) & 1;
    return row[name] ?? 0;
  };
  assert.deepEqual(pipelineOccupancy(bit, [1, 3, 5, 7, 9]), [
    [1, 0, -1, -1, -1, -1],
    [3, 4, 0, -1, -1, -1],
    [5, -1, -1, 0, -1, -1],
    [7, -1, -1, -1, 0, -1],
    [9, -1, -1, -1, -1, 0],
  ]);
  assert.equal(
    pipelineOccupancy(() => undefined, [1]),
    null,
  );
}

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
  const edit = {
    design: "demo",
    scope: "top",
    fps: 24,
    shots: [{ title: "Transfer", frames: 3, from: 0, to: 12, signals: ["bus", "local[1:0]"] }],
  };
  for (const [file, text] of Object.entries({
    "layout.def": def,
    "tech.lef": lef,
    "data.vcd": vcd,
    "edit.json": JSON.stringify(edit),
  }))
    writeFileSync(join(root, file), text);
  execFileSync(
    process.argv[2] || "cmake",
    ["-E", "tar", "cf", "layout.zip", "--format=zip", "--", "layout.def", "tech.lef"],
    { cwd: root },
  );
  const args = [
    fileURLToPath(new URL("../../tools/activity/compose.mjs", import.meta.url)),
    "layout.zip",
    "data.vcd",
    "edit.json",
    "player.html",
  ];
  execFileSync(process.execPath, args, { cwd: root });
  const html = readFileSync(join(root, "player.html"), "utf8");
  assert.ok(html.includes(readFileSync(new URL("../../LICENSE", import.meta.url), "utf8")));
  const model = JSON.parse(html.match(/type="application\/json">(.*?)<\/script>/s)[1]);
  assert.equal(model.timescale, "10ps");
  const [bus, local] = model.channels;
  assert.deepEqual(bus.events, [
    [0, "xx"],
    [4, "10"],
    [12, "01"],
  ]);
  assert.deepEqual(
    bus.bits.map((b) => [b.key, b.offset]),
    [["bus[2]", 0]],
  );
  assert.deepEqual(bus.bits[0].terminals, [["u1/Z", 1.5, 2.5, "source"]]);
  assert.deepEqual(bus.bits[0].segments, [[1, 1, 2, 1, 7, 0.1]]);
  assert.deepEqual(local.events, [
    [0, "00"],
    [4, "1z"],
  ]);
  assert.equal(local.bits.length, 2);
  // Film activity is indexed by physical net order. Even an identically named
  // reroute must fail before a previous deliverable is replaced.
  const tool = (file) => fileURLToPath(new URL("../../tools/film/" + file, import.meta.url));
  const bake = [tool("bake.mjs"), "layout.zip", "film.vcd", "activity.json", "2", "12", "top"];
  const invocation = (args) => spawnSync(process.execPath, args, { cwd: root, encoding: "utf8" });
  writeFileSync(join(root, "film.vcd"), vcd);
  assert.match(invocation(bake).stderr, /known value/);
  const binary = vcd.replace("bx !", "b0 !").replace("z#", "1#");
  writeFileSync(join(root, "film.vcd"), binary);
  execFileSync(process.execPath, bake, { cwd: root });
  const baked = JSON.parse(readFileSync(join(root, "activity.json"), "utf8"));
  assert.deepEqual(baked.sources.geometry, model.geometry);
  assert.deepEqual(baked.nets[0].slice(1), [0, [2, 10], 0]);
  assert.match(invocation([...bake.slice(0, -2), "13", "top"]).stderr, /exceeds/);
  assert.match(invocation([...bake.slice(0, -1), "missing"]).stderr, /scope/);
  writeFileSync(join(root, "bad-receipt.json"), "{}");
  assert.match(invocation([...bake, "bad-receipt.json"]).stderr, /provenance mismatch/);
  // With valid held high over adjacent clocks, each edge uses the pre-edge
  // architectural values. A nonzero window retains the preceding commit.
  const pipeline = binary
    .replace(
      "$upscope",
      `$var wire 1 c clk $end
$var wire 1 v retire_valid $end
$var wire 4 p retire_pc [3:0] $end
$upscope`,
    )
    .replace("$dumpvars", "$dumpvars\n0c\n1v\nb0000 p")
    .replace("#4", "#1\n1c\nb0100 p\n#2\n0c\n#3\n1c\nb1000 p\n#4");
  writeFileSync(join(root, "pipeline.vcd"), pipeline);
  const edges = [...bake];
  edges[2] = "pipeline.vcd";
  edges[3] = "edges.json";
  execFileSync(process.execPath, edges, { cwd: root });
  const commits = JSON.parse(readFileSync(join(root, "edges.json"), "utf8")).retirements;
  assert.deepEqual(
    commits.map((r) => [r.at, r.pc]),
    [
      [-1, 0],
      [1, 4],
    ],
  );
  const shot = {
    duration: 1,
    time: [
      [0, 0],
      [1, 10],
    ],
    trace: { from: 2, to: 12 },
    camera: [{ t: 0, pos: [0, 0, 5], look: [0, 0, 0] }],
  };
  const pack = [tool("build.mjs"), "layout.zip", "activity.json", "shot.json", "film.html"];
  writeFileSync(join(root, "shot.json"), JSON.stringify(shot));
  execFileSync(process.execPath, pack, { cwd: root });
  const original = readFileSync(join(root, "film.html"));
  for (const file of [
    "LICENSE",
    "tools/viewer/vendor/LICENSE-three.txt",
    "tools/viewer/fonts/archivo-OFL.txt",
    "tools/viewer/fonts/jetbrainsmono-OFL.txt",
  ]) {
    assert.ok(original.includes(readFileSync(new URL("../../" + file, import.meta.url))), file);
  }
  // A narration cue follows the first matching committed write inside the window.
  const write = { pc: 4, rd: 2, data: 14 };
  const cueShot = {
    ...shot,
    time: [
      [0, 0],
      [0.5, { firstWrite: write }],
    ],
  };
  writeFileSync(join(root, "shot.json"), JSON.stringify(cueShot));
  assert.match(invocation(pack).stderr, /Missing committed write/);
  assert.deepEqual(readFileSync(join(root, "film.html")), original);
  for (const at of [4, 6]) {
    const retirements = [-1, 1, at, 9].map((t) => ({ at: t, ...write, write: Number(t !== 1) }));
    const edit = shotModule.resolveFilmShot({ width: 16, height: 16, fps: 30 }, cueShot, {
      ...baked,
      retirements,
    });
    assert.deepEqual(edit.time, [
      [0, 0],
      [0.5, at],
    ]);
  }
  const sidecar = [tool("sidecar.mjs"), "activity.json", "shot.json", "sidecar.json"];
  const programs = [
    { from: 2, to: 6, asm: { 4: "addi r2, r0, 7", 8: "jal r0, 0" } },
    { from: 6, to: 12, asm: { 4: "add r2, r3, r5", 8: "jal r0, 0" } },
  ];
  const boundShot = { ...shot, fps: 24, programs, requiredWrite: { at: 4, ...write } };
  writeFileSync(join(root, "shot.json"), JSON.stringify(boundShot));
  const boundActivity = {
    ...baked,
    pipeline: [[4, -1, -1, -1, -1, 4]],
    retirements: [{ ...write, at: 4, write: 1 }],
    readouts: {
      clk: { initial: 0 },
      reset: { initial: 0 },
      retire_valid: { initial: 0 },
      retire_pc: { initial: 0 },
      wb_write: { initial: 0 },
      wb_rd: { initial: 0 },
      wb_data: { initial: 0 },
      imem_req_addr: { initial: 0 },
    },
  };
  writeFileSync(join(root, "activity.json"), JSON.stringify(boundActivity));
  execFileSync(process.execPath, sidecar, { cwd: root });
  const previousSidecar = readFileSync(join(root, "sidecar.json"), "utf8");
  const evidence = JSON.parse(previousSidecar);
  assert.equal(evidence.fps, 24);
  assert.deepEqual(evidence.retire, [{ t: 0.4, pc: 4, rd: 2, value: 14, traceTick: 6 }]);
  assert.deepEqual(evidence.cycles, [{ t: 0.4, slots: [-1, -1, -1, -1, 4], traceTick: 6 }]);
  assert.deepEqual(evidence.programs, programs);
  assert.deepEqual(evidence.asm, { 8: "jal r0, 0" });
  writeFileSync(
    join(root, "activity.json"),
    JSON.stringify({
      ...boundActivity,
      retirements: [{ ...boundActivity.retirements[0], data: 15 }],
    }),
  );
  for (const args of [pack, sidecar]) {
    const failed = invocation(args);
    assert.notEqual(failed.status, 0);
    assert.match(failed.stderr, /Missing required committed write/);
  }
  assert.deepEqual(readFileSync(join(root, "film.html")), original);
  assert.equal(readFileSync(join(root, "sidecar.json"), "utf8"), previousSidecar);
  writeFileSync(join(root, "activity.json"), JSON.stringify(baked));
  const badFocus = { ...shot, camera: [{ ...shot.camera[0], focus: [1, 1] }] };
  assert.throws(
    () => shotModule.resolveFilmShot({ width: 16, height: 16, fps: 30 }, badFocus, baked),
    /seven stage values/,
  );
  assert.throws(
    () =>
      shotModule.resolveFilmShot(
        { width: 16, height: 16, fps: 30 },
        { ...shot, strip: { from: 0, to: 1 } },
        baked,
      ),
    /pipeline occupancy/,
  );
  assert.equal(baked.stages.cells.length, 1);
  const filmJson = (name) =>
    JSON.parse(readFileSync(new URL("../../tools/film/" + name, import.meta.url)));
  const silicon = filmJson("shots/silicon.json");
  const defaults = filmJson("defaults.json");
  const registerBeat = shotModule.resolveFilmShot(defaults, silicon, {
    ...baked,
    ...defaults.trace,
    readouts: Object.fromEntries(
      [
        "clk",
        "reset",
        "retire_valid",
        "retire_pc",
        "wb_write",
        "wb_rd",
        "wb_data",
        "imem_req_addr",
      ].map((name) => [name, { initial: 0 }]),
    ),
    retirements: [{ ...write, at: 29, write: 1 }],
  });
  const resultFrame = 25.5 * registerBeat.fps;
  assert.ok(shotModule.filmTickAt(registerBeat.time, (resultFrame - 1) / registerBeat.fps) < 29);
  assert.equal(shotModule.filmTickAt(registerBeat.time, resultFrame / registerBeat.fps), 29);
  assert.ok(
    registerBeat.captions.some((c) => c.text.includes("add r2") && c.from <= 25.5 && c.to > 25.5),
  );
  writeFileSync(join(root, "shot.json"), JSON.stringify({ ...shot, trace: { from: 0, to: 10 } }));
  assert.match(invocation(pack).stderr, /different activity bake/);
  writeFileSync(join(root, "layout.def"), def.replace("10000 10000", "11000 11000"));
  execFileSync(
    process.argv[2] || "cmake",
    ["-E", "tar", "cf", "reroute.zip", "--format=zip", "--", "layout.def", "tech.lef"],
    { cwd: root },
  );
  assert.match(
    invocation([pack[0], "reroute.zip", ...pack.slice(2)]).stderr,
    /different physical bundle/,
  );
  assert.deepEqual(readFileSync(join(root, "film.html")), original);
  if (process.argv.includes("--video")) {
    const viewerDir = new URL("../../tools/viewer/", import.meta.url);
    const document = readFileSync(new URL("index.html", viewerDir), "utf8");
    const zip = readFileSync(join(root, "layout.zip")).toString("base64");
    const inputs = JSON.stringify({ zip, html }).replaceAll("<", "\\u003c");
    const smoke = `<script>addEventListener("load", async () => {
      try {
        const { zip, html } = ${inputs};
        function choose(id, name, data) {
          const target = window.document.getElementById(id);
          const files = new DataTransfer();
          files.items.add(new File([data], name));
          target.files = files.files;
          target.dispatchEvent(new Event("change"));
        }
        async function waitFor(condition) {
          for (let i = 0; i < 800; i++) {
            if (condition()) return;
            await new Promise(done => setTimeout(done, 25));
          }
          throw Error(window.document.getElementById("message").value || "timed out");
        }
        const el = id => window.document.getElementById(id);
        window.loadWaferSurface = async () => { throw Error("test surface decode"); };
        choose("bundleFiles","layout.zip",Uint8Array.from(atob(zip), c => c.charCodeAt(0)));
        el("loader").requestSubmit();
        await waitFor(() => el("viewport").querySelector("canvas"));
        if (!el("message").textContent.includes("test surface decode")) throw Error("missing surface warning");
        choose("activityFile","clip.html",html);
        await waitFor(() => !el("activityControls").hidden);
        el("activityFrame").value = 2;
        el("activityFrame").dispatchEvent(new Event("input"));
        if (!el("activityStatus").textContent.includes("tick 12")) throw Error("wrong frame");
        choose("activityFile","bad.html",html.replace(/"def":"[a-f0-9]{64}"/, '"def":"wrong"'));
        await waitFor(() => el("activityStatus").textContent.includes("different DEF"));
        if (el("activityControls").hidden) throw Error("lost working layout");
        const originalScene = el("viewport");
        THREE.WebGLRenderer = class { constructor() { throw Error("test replacement failure"); } };
        el("loader").requestSubmit();
        await waitFor(() => el("message").textContent.includes("test replacement failure"));
        if (el("viewport") !== originalScene || el("activityControls").hidden) throw Error("lost previous scene");
        window.document.body.dataset.smoke = "passed";
      } catch (error) { window.document.body.dataset.smoke = error.message; }
    });</script>`;
    const testPage = join(root, "viewer-test.html");
    writeFileSync(
      testPage,
      document
        .replace("<head>", '<head><base href="' + viewerDir.href + '">')
        .replace("</body>", () => smoke + "</body>"),
    );
    const chrome =
      process.env.CHROME ||
      (process.platform === "darwin"
        ? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        : "chromium");
    const dom = execFileSync(
      chrome,
      [
        "--headless",
        "--use-angle=swiftshader",
        "--enable-unsafe-swiftshader",
        "--user-data-dir=" + join(root, "profile"),
        "--virtual-time-budget=90000",
        "--dump-dom",
        testPage,
      ],
      { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"], maxBuffer: 12 * 1024 * 1024 },
    );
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
    writeFileSync(
      cutPage,
      html.replace("</html>", () => cutTest + "</html>"),
    );
    const edited = execFileSync(
      chrome,
      [
        "--headless",
        "--disable-gpu",
        "--user-data-dir=" + join(root, "profile"),
        "--virtual-time-budget=3000",
        "--dump-dom",
        cutPage,
      ],
      { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] },
    );
    assert.equal(edited.match(/<body data-cut="([^"]*)"/)?.[1], "[6,12]");
    const exporter = fileURLToPath(new URL("../../tools/activity/export.mjs", import.meta.url));
    execFileSync(process.execPath, [exporter, "player.html", "test.mp4"], { cwd: root });
    const previousVideo = readFileSync(join(root, "test.mp4"));
    const fault = `<script>
      const drawFrame = circuitClip.render;
      circuitClip.render = frame => {
        if (frame === 1) throw Error("injected frame failure");
        return drawFrame(frame);
      };
    </script>`;
    writeFileSync(
      join(root, "broken.html"),
      html.replace("</html>", () => fault + "</html>"),
    );
    const failed = invocation([exporter, "broken.html", "test.mp4"]);
    assert.notEqual(failed.status, 0);
    assert.match(failed.stderr, /injected frame failure/);
    assert.deepEqual(readFileSync(join(root, "test.mp4")), previousVideo);
    assert.deepEqual(
      readdirSync(root).filter((name) => name.startsWith("test.mp4.")),
      [],
    );
    execFileSync(process.execPath, [exporter, "player.html", "test.mp4"], { cwd: root });
    const probe = JSON.parse(
      execFileSync("ffprobe", ["-v", "error", "-show_streams", "-of", "json", "test.mp4"], {
        cwd: root,
        encoding: "utf8",
      }),
    ).streams[0];
    assert.deepEqual(
      [probe.codec_name, probe.width, probe.height, probe.nb_frames],
      ["h264", 1920, 1080, "3"],
    );
  }
  writeFileSync(join(root, "edit.json"), JSON.stringify({ ...edit, sha256: { vcd: "wrong" } }));
  assert.match(
    spawnSync(process.execPath, args, { cwd: root, encoding: "utf8" }).stderr,
    /digest mismatch/,
  );
  assert.equal(readFileSync(join(root, "player.html"), "utf8"), html);
  writeFileSync(join(root, "edit.json"), JSON.stringify({ ...edit, scope: "other" }));
  assert.match(
    spawnSync(process.execPath, args, { cwd: root, encoding: "utf8" }).stderr,
    /No trace values|Missing scalar/,
  );
} finally {
  rmSync(root, { recursive: true, force: true });
}
