"use strict";

// The subsystem table: how cells and nets of a routed RISC-DOOM core or SoC
// group into the blocks the subsystem view colours and explodes. It is data;
// groups.js applies it (instances, then registers and the logic feeding them,
// then net names). Patterns are matched against unescaped DEF names, so they
// hold for the bare core ("fetch.pc") and inside a SoC ("soc.core.fetch.pc").
//
// groups: id, label, colour (linear RGB) and explode order (0 = bottom).
// instances: { class, master, instance, group } regexes on the LEF macro class,
//   the master and the instance name; the first matching rule fixes a cell.
// registers: [net name pattern, group of the flip-flop, group of its logic].
// nets: [net name pattern, group], applied last.
const SUBSYSTEMS = {
  groups: [
    { id: "fetch", label: "Fetch", color: [0.22, 0.55, 1.0], explode: 11 },
    { id: "decode", label: "Decode", color: [0.16, 0.95, 0.52], explode: 10 },
    { id: "execute", label: "Execute registers", color: [1.0, 0.62, 0.12], explode: 9 },
    { id: "alu", label: "ALU and results", color: [1.0, 0.86, 0.22], explode: 8 },
    { id: "muldiv", label: "Multiply / divide", color: [0.5, 0.92, 0.95], explode: 7 },
    { id: "csr", label: "CSR and traps", color: [1.0, 0.45, 0.66], explode: 6 },
    { id: "lsu", label: "Load / store", color: [0.88, 0.28, 1.0], explode: 5 },
    { id: "writeback", label: "Write back", color: [1.0, 0.27, 0.22], explode: 4 },
    { id: "regfile", label: "Register file", color: [0.72, 0.78, 0.9], explode: 3 },
    { id: "texel", label: "Texel pipeline", color: [0.7, 0.45, 1.0], explode: 12 },
    { id: "uart", label: "UART", color: [1.0, 0.58, 0.36], explode: 12 },
    { id: "rombus", label: "ROM bus", color: [0.62, 0.78, 0.3], explode: 2 },
    { id: "interconnect", label: "Interconnect", color: [0.95, 0.8, 0.56], explode: 2 },
    { id: "sram", label: "Data SRAM", color: [0.3, 0.88, 0.76], explode: 1 },
    { id: "clock", label: "Clock tree", color: [0.36, 0.42, 1.0], explode: 0 },
    { id: "io", label: "Pad ring", color: [0.82, 0.8, 0.74], explode: 0 },
    { id: "other", label: "Other", color: [0.32, 0.36, 0.44], explode: 0 }
  ],
  instances: [
    { master: "^(FILLCELL|TAPCELL|ANTENNA)", group: "other" },
    { class: "^(PAD|ENDCAP)$", group: "io" },
    { class: "^COVER$", instance: "BOND|bond", group: "io" },
    // TP1 keeps its colormap banks inside the texel pipeline.
    { class: "^BLOCK$", instance: "(^|\\.)(with_tp\\d*|colormaps)\\.", group: "texel" },
    { class: "^BLOCK$", master: "ram|RAM", group: "sram" },
    { class: "^BLOCK$", instance: "ram", group: "sram" },
    { master: "^CLKBUF", group: "clock" }
  ],
  registers: [
    // SoC blocks around the core.
    ["(^|\\.)with_uart\\d*\\.", "uart", "uart"],
    ["(^|\\.)with_sram\\d*\\.arbiter\\.", "interconnect", "interconnect"],
    ["(^|\\.)with_sram\\d*\\.", "sram", "sram"],
    ["(^|\\.)with_tp\\d*\\.|(^|\\.)texel", "texel", "texel"],
    ["(^|\\.)(rom_|read_rom)", "rombus", "rombus"],
    // The core, by pipeline register.
    ["(^|\\.)fetch\\.buffered_instruction\\[", "decode", "fetch"],
    ["(^|\\.)fetch\\.", "fetch", "fetch"],
    ["(^|\\.)d_pc\\[", "decode", "fetch"],
    ["(^|\\.)(muldiv|ext)[._]", "muldiv", "muldiv"],
    ["(^|\\.)(m_csr|q_csr|commit\\.csr|commit\\.trap_)", "csr", "csr"],
    // Operand registers: the logic in front of them is the register file's
    // read ports and the forwarding network.
    ["(^|\\.)x_(lhs|rhs)\\[", "execute", "regfile"],
    ["(^|\\.)(execute\\.|x_)", "execute", "decode"],
    // The ALU's adder also forms data addresses, and the completion queue
    // holds integer results as well as loads: the logic in front of both is
    // the ALU's.
    ["(^|\\.)(q_value|dmem_req_addr)", "lsu", "alu"],
    ["(^|\\.)(memory\\.|dmem_|lsu_|q_|m_store_data)", "lsu", "lsu"],
    ["(^|\\.)m_", "alu", "alu"],
    ["(^|\\.)(commit\\.|retire_|wb_|halted$)", "writeback", "writeback"],
    ["(^|\\.)regfile\\.", "regfile", "regfile"],
    // SoC glue registers left over.
    ["^soc\\.", "interconnect", "interconnect"]
  ],
  nets: [
    ["(^|\\.)clk$|^clknet_", "clock"]
  ],
  // The groups each pipeline stage (fetch, decode, execute, memory, write back)
  // lights when an instruction enters it.
  stages: [["fetch"], ["decode"], ["execute", "alu"], ["lsu", "csr"], ["writeback", "regfile"]]
};
