"use strict";

const assert = require("node:assert/strict");
const viewer = require("../../tools/viewer/node.cjs");
const {
  netlistGraph,
  subsystemGroups,
  subsystemBounds,
  SUBSYSTEMS,
  clockTreeDepth,
  routeDistances,
  ioSelection,
} = viewer;

const layout = {
  die: [0, 0, 20, 20],
  cells: [
    ["pad_tx.io", "PAD_OUT", 0, 0, 2, 2],
    ["IO_BOND_pad_tx.io", "BOND", 0, 0, 1, 1],
    ["cts_root", "CLKBUF_X3", 3, 3, 1, 1],
    ["cts_leaf", "CLKBUF_X1", 5, 3, 1, 1],
    ["_ff_", "DFF_X1", 7, 3, 1, 1],
    ["_logic_", "NAND2_X1", 8, 3, 1, 1],
    ["soc.with_sram0.bank", "fakeram45_1024x32", 9, 8, 3, 4],
    ["pad_vdd_w", "PAD_VDD", 0, 10, 2, 2],
    ["IO_BOND_pad_vdd_w", "BOND", 0, 10, 1, 1],
  ],
  pins: [
    ["clk", 3, 0, 1, "INPUT"],
    ["tx", 0, 0, 3, "OUTPUT"],
  ],
  macroClass: new Map([
    ["PAD_OUT", "PAD"],
    ["PAD_VDD", "PAD"],
    ["BOND", "COVER"],
    ["fakeram45_1024x32", "BLOCK"],
  ]),
  nets: [
    ["clk", false, [], []],
    ["clk_1", false, [], []],
    ["clk_2", false, [], []],
    ["soc.core.x_pc[2]", false, [], []],
    ["data", false, [], []],
    ["tx", true, [], []],
    [
      "branch",
      false,
      [
        [1, 4, 2, 10, 2],
        [1, 6, 2, 6, 6],
        [2, 6, 6, 6, 10],
        [2, 3, 2, 6, 2],
        [1, 6, 10, 6, 12],
      ],
      [[1, 6, 6]],
    ],
    ["VDD", true, [[1, 1, 10, 9, 10]], []],
  ],
  terminals: new Map([
    [
      "clk",
      [
        ["clk", 3, 0, "source"],
        ["cts_root/A", 3, 3, "cell"],
      ],
    ],
    [
      "clk_1",
      [
        ["cts_root/Z", 4, 3, "source"],
        ["cts_leaf/A", 5, 3, "cell"],
      ],
    ],
    [
      "clk_2",
      [
        ["cts_leaf/Z", 6, 3, "source"],
        ["_ff_/CK", 7, 3, "cell"],
      ],
    ],
    [
      "soc.core.x_pc[2]",
      [
        ["_ff_/Q", 7, 3, "source"],
        ["pad_tx.io/A", 1, 1, "cell"],
      ],
    ],
    [
      "data",
      [
        ["_logic_/ZN", 8, 3, "source"],
        ["_ff_/D", 7, 3, "cell"],
      ],
    ],
    [
      "tx",
      [
        ["tx", 0, 0, "port"],
        ["pad_tx.io/PAD", 0, 0, "cell"],
        ["IO_BOND_pad_tx.io/PAD", 0, 0, "cell"],
      ],
    ],
  ]),
};
const graph = netlistGraph(layout);
const groups = subsystemGroups(layout, graph, SUBSYSTEMS);
assert.deepEqual(
  Array.from(groups.cells, (g) => groups.ids[g]),
  ["io", "io", "clock", "clock", "execute", "decode", "sram", "io", "io"],
);
assert.deepEqual(subsystemBounds(layout, groups).get("sram"), [9, 8, 12, 12]);

const cts = clockTreeDepth(layout, graph);
assert.equal(cts.depth, 2);
assert.deepEqual(
  [...cts.nets],
  [
    [0, 0],
    [1, 1],
    [2, 2],
  ],
);
assert.deepEqual(
  [...cts.cells],
  [
    [2, 1],
    [3, 2],
    [4, 2],
  ],
);

const { nets, cells } = ioSelection(layout, graph, "pad:tx");
assert.deepEqual(
  [...nets],
  [
    [5, 0],
    [3, 0],
  ],
);
assert.equal(cells.get(0), 0);
assert.equal(cells.get(1), 0);
assert.equal(cells.get(4), -1);
assert.equal(ioSelection(layout, graph, "pin:tx").nets.get(3), -1);
const supply = ioSelection(layout, graph, "pad:vdd_w");
assert.deepEqual([...supply.nets], [[7, 0]]);
assert.deepEqual(
  [...supply.cells],
  [
    [7, 0],
    [8, 0],
  ],
);
assert.equal(
  viewer.ioList(layout, graph).find((pad) => pad.anchor === "pad:vdd_w").direction,
  "SUPPLY",
);

// Starting inside a segment splits it. Branches share the prefix to the
// junction. The same-coordinate layer crossing without a via stays dark.
assert.deepEqual(routeDistances(layout, 6, [[5, 2, 1]]), [
  [1, 4, 2, 5, 2, 1, 0],
  [1, 5, 2, 6, 2, 0, 1],
  [1, 6, 2, 10, 2, 1, 5],
  [1, 6, 2, 6, 6, 1, 5],
  [2, 6, 6, 6, 10, 5, 9],
]);

// Clipping is independent of DEF segment direction, including a wavefront
// before the route starts and a fully lit route extending beyond its end.
const { clipRouteSegment } = viewer;
const ascending = [1, 0, 7, 10, 7, 1, 11];
const descending = [1, 10, 7, 0, 7, 11, 1];
for (const segment of [ascending, descending]) {
  assert.deepEqual(clipRouteSegment(segment, 4, 7), [1, 3, 7, 6, 7]);
  assert.deepEqual(clipRouteSegment(segment, -3, 4), [1, 0, 7, 3, 7]);
  assert.deepEqual(clipRouteSegment(segment, 0, Infinity), [1, 0, 7, 10, 7]);
  assert.equal(clipRouteSegment(segment, -3, 0), null);
}
