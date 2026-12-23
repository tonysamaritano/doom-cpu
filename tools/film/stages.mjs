import viewer from "../viewer/node.cjs";
const { netlistGraph, registerGroups } = viewer;

// Recover the RISC-DOOM pipeline stages from a flattened, routed netlist, and
// the instruction in each stage on every clock from the gate-level trace.
//
// Synthesis flattens the core, so cells carry anonymous names. The pipeline
// registers keep their RTL net names. Each flip-flop is placed in the stage that
// its register feeds (the ID/EX register belongs to EX, because it switches as
// an instruction enters EX). Combinational logic belongs to the stage whose
// registers it computes: the logic in front of the ID/EX register is decode.
// A gate that reaches registers of different stages at the same depth is shared
// (hazard, stall and forwarding control) and stays neutral.
export const STAGE_NAMES = ["IF", "ID", "EX", "MEM", "WB", "RF"];
export const OTHER = STAGE_NAMES.length;
const [IF, ID, EX, MEM, WB, RF] = STAGE_NAMES.keys();

// Older routed chips have the core directly under the SoC. The shared
// processor boundary adds one instance to the flattened signal names.
const CHIP_CORE = /^soc\.(?:processor\.)?core\./;
export function chipCorePrefix(layout) {
  for (const [name] of layout.nets) {
    const match = name.match(CHIP_CORE);
    if (match) return match[0];
  }
  return "";
}

// [register net name, stage of the flip-flop, stage of the logic feeding it]
const REGISTERS = [
  [/^fetch\.buffered_instruction\[/, ID, IF],
  [/^fetch\./, IF, IF],
  [/^d_pc\[/, ID, IF],
  [/^(execute\.|x_)/, EX, ID],
  [/^memory\./, MEM, MEM],
  [/^(m_|dmem_|lsu_)/, MEM, EX],
  [/^(commit\.|retire_|wb_|halted$)/, WB, MEM],
  [/^regfile\./, RF, WB],
];
export function pipelineStages(layout, graph = netlistGraph(layout, { packagePorts: false })) {
  const { cells, nets, unclassified } = registerGroups(
    layout,
    graph,
    REGISTERS,
    OTHER,
    new Map(),
    (name) => name.replace(CHIP_CORE, ""),
  );
  const counts = Object.fromEntries(
    [...STAGE_NAMES, "other"].map((name, s) => [
      name,
      cells.reduce(
        (n, c, i) => n + (c === s && !/^(FILLCELL|TAPCELL)/.test(layout.cells[i][1])),
        0,
      ),
    ]),
  );
  return { cells, nets, counts, unclassified, netIndex: graph.netIndex };
}

// The instruction in each stage during every clock cycle, from pipeline
// registers sampled just before each rising edge. `bit(name, tick)` returns a
// traced net value or undefined. A cycle record is [edge, IF, ID, EX, MEM, WB]
// with -1 for an empty stage; the cycle runs up to and including its edge.
export function pipelineOccupancy(bit, edges) {
  const has = (name) => bit(name, edges[0] - 1) !== undefined;
  const bus = (name, tick) => {
    let value = 0;
    for (let i = 0; i < 32; ++i) {
      const b = bit(name + "[" + i + "]", tick);
      if (b === undefined && i > 1)
        throw Error("Pipeline readout " + name + "[" + i + "] is not traced");
      value |= (b ?? 0) << i;
    }
    return value >>> 0;
  };
  const singles = [
    "reset",
    "imem_req_valid",
    "imem_req_ready",
    "imem_rsp_valid",
    "x_valid",
    "m_valid",
    "commit.valid",
  ];
  if (!edges.length || !singles.every(has) || !has("d_pc[2]")) return null;
  const cycles = [];
  let fetching = -1,
    decoding = -1,
    since = 0;
  // A redirect makes the fetch unit drop a response as stale, and that flag
  // has no named net. Only a word that reaches the ID/EX register was decoded.
  const discard = () => {
    if (decoding >= 0) for (let i = since; i < cycles.length; ++i) cycles[i][2] = -1;
    decoding = -1;
  };
  for (const edge of edges) {
    const t = edge - 1;
    if (bit("reset", t)) {
      discard();
      fetching = -1;
      cycles.push([edge, -1, -1, -1, -1, -1]);
      continue;
    }
    const ex = bit("x_valid", t) ? bus("execute.pc", t) : -1;
    const mem = bit("m_valid", t) ? bus("m_pc", t) : -1;
    const wb = bit("commit.valid", t) ? bus("retire_pc", t) : -1;
    // The decoded word moves on when the ID/EX register takes it.
    if (decoding >= 0 && ex === decoding) decoding = -1;
    // A response hands the fetched word to decode in the same cycle.
    if (bit("imem_rsp_valid", t) && fetching >= 0) {
      discard();
      decoding = bus("d_pc", t);
      since = cycles.length;
      fetching = -1;
    }
    let fetch = fetching;
    if (bit("imem_req_valid", t) && bit("imem_req_ready", t))
      fetch = fetching = bus("imem_req_addr", t);
    cycles.push([edge, fetch, decoding, ex, mem, wb]);
  }
  discard();
  return cycles;
}
