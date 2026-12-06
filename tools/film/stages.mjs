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

// [register net name, stage of the flip-flop, stage of the logic feeding it]
const REGISTERS = [
  [/^fetch\.buffered_instruction\[/, ID, IF],
  [/^fetch\./, IF, IF],
  [/^d_pc\[/, ID, IF],
  [/^(execute\.|x_)/, EX, ID],
  [/^memory\./, MEM, MEM],
  [/^(m_|dmem_|lsu_)/, MEM, EX],
  [/^(commit\.|retire_|wb_|halted$)/, WB, MEM],
  [/^regfile\./, RF, WB]
];
const isFlop = master => /^(DFF|SDFF|DLH|DLL)/.test(master);
const clockPin = pin => /^(CK|CLK|G|GN)$/.test(pin);

export function pipelineStages(layout) {
  const cellIndex = new Map(layout.cells.map((cell, i) => [cell[0], i]));
  const netIndex = new Map(), driver = new Map(), outputs = new Map(), inputs = new Map(), loads = new Map();
  layout.nets.forEach(([name, special], index) => {
    if (special) return;
    const key = name.replace(/\\([\[\]])/g, "$1");
    netIndex.set(key, index);
    for (const [terminal,,, role] of layout.terminals.get(key) ?? []) {
      const slash = terminal.lastIndexOf("/");
      const cell = slash < 0 ? undefined : cellIndex.get(terminal.slice(0, slash));
      if (cell === undefined) continue;
      const pin = terminal.slice(slash + 1);
      const add = (map, k, v) => (map.get(k) ?? map.set(k, []).get(k)).push(v);
      if (role === "source") { driver.set(index, cell); add(outputs, cell, index); }
      else { add(inputs, cell, [index, pin]); add(loads, index, cell); }
    }
  });
  const master = cell => layout.cells[cell][1];
  const plainName = index => layout.nets[index][0].replace(/\\([\[\]])/g, "$1");
  // A register's name may sit one buffer past its flip-flop.
  function registerName(cell) {
    const nets = outputs.get(cell) ?? [];
    const named = nets.map(plainName).find(n => !n.startsWith("_"));
    if (named) return named;
    for (const net of nets)
      for (const load of loads.get(net) ?? [])
        if (/^(BUF|CLKBUF)_/.test(master(load))) {
          const name = (outputs.get(load) ?? []).map(plainName).find(n => !n.startsWith("_"));
          if (name) return name;
        }
  }

  const cells = new Int8Array(layout.cells.length).fill(OTHER);
  const unclassified = [];
  const seeds = [];
  layout.cells.forEach((_, cell) => {
    if (!isFlop(master(cell))) return;
    const name = registerName(cell);
    const rule = name && REGISTERS.find(([pattern]) => pattern.test(name));
    if (!rule) { unclassified.push(name ?? layout.cells[cell][0]); return; }
    cells[cell] = rule[1];
    for (const [net, pin] of inputs.get(cell) ?? []) if (!clockPin(pin)) seeds.push([net, rule[2]]);
  });
  // Breadth-first from every register input back through combinational logic.
  const claim = new Map(), depth = new Map();
  let frontier = seeds, level = 0;
  while (frontier.length) {
    const next = [];
    for (const [net, stage] of frontier) {
      const cell = driver.get(net);
      if (cell === undefined || isFlop(master(cell)) || /^CLKBUF/.test(master(cell))) continue;
      if (claim.has(cell)) {
        if (depth.get(cell) === level && claim.get(cell) !== stage) claim.set(cell, OTHER);
        continue;
      }
      claim.set(cell, stage);
      depth.set(cell, level);
      for (const [input] of inputs.get(cell) ?? []) next.push([input, stage]);
    }
    frontier = next;
    level++;
  }
  for (const [cell, stage] of claim) cells[cell] = stage;

  // A net belongs to its driver; an undriven input to its loads if they agree.
  const nets = new Int8Array(layout.nets.length).fill(OTHER);
  for (const [, index] of netIndex) {
    const d = driver.get(index);
    if (d !== undefined) { nets[index] = cells[d]; continue; }
    const stages = new Set((loads.get(index) ?? []).map(c => cells[c]));
    if (stages.size === 1) nets[index] = [...stages][0];
  }
  const counts = Object.fromEntries([...STAGE_NAMES, "other"].map((name, s) => [name,
    cells.reduce((n, c, i) => n + (c === s && !/^(FILLCELL|TAPCELL)/.test(master(i))), 0)]));
  return { cells, nets, counts, unclassified, netIndex };
}

// The instruction in each stage during every clock cycle, from pipeline
// registers sampled just before each rising edge. `bit(name, tick)` returns a
// traced net value or undefined. A cycle record is [edge, IF, ID, EX, MEM, WB]
// with -1 for an empty stage; the cycle runs up to and including its edge.
export function pipelineOccupancy(bit, edges) {
  const has = name => bit(name, edges[0] - 1) !== undefined;
  const bus = (name, tick) => {
    let value = 0;
    for (let i = 0; i < 32; ++i) {
      const b = bit(name + "[" + i + "]", tick);
      if (b === undefined && i > 1) throw Error("Pipeline readout " + name + "[" + i + "] is not traced");
      value |= (b ?? 0) << i;
    }
    return value >>> 0;
  };
  const singles = ["reset", "imem_req_valid", "imem_req_ready", "imem_rsp_valid", "x_valid", "m_valid", "commit.valid"];
  if (!edges.length || !singles.every(has) || !has("d_pc[2]")) return null;
  const cycles = [];
  let fetching = -1, decoding = -1, since = 0;
  // A redirect makes the fetch unit drop a response as stale, and that flag
  // has no named net. Only a word that reaches the ID/EX register was decoded.
  const discard = () => {
    if (decoding >= 0) for (let i = since; i < cycles.length; ++i) cycles[i][2] = -1;
    decoding = -1;
  };
  for (const edge of edges) {
    const t = edge - 1;
    if (bit("reset", t)) { discard(); fetching = -1; cycles.push([edge, -1, -1, -1, -1, -1]); continue; }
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
    if (bit("imem_req_valid", t) && bit("imem_req_ready", t)) fetch = fetching = bus("imem_req_addr", t);
    cycles.push([edge, fetch, decoding, ex, mem, wb]);
  }
  discard();
  return cycles;
}
