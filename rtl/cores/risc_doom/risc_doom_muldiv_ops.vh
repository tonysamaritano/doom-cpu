`ifndef RISC_DOOM_MULDIV_OPS_VH
`define RISC_DOOM_MULDIV_OPS_VH

// Internal controls shared by decode and the multiply/divide unit.
`define RISC_DOOM_MULDIV_MUL 3'd0
`define RISC_DOOM_MULDIV_MULH 3'd1
`define RISC_DOOM_MULDIV_MULHSU 3'd2
`define RISC_DOOM_MULDIV_MULHU 3'd3
`define RISC_DOOM_MULDIV_DIV 3'd4
`define RISC_DOOM_MULDIV_DIVU 3'd5
`define RISC_DOOM_MULDIV_REM 3'd6
`define RISC_DOOM_MULDIV_REMU 3'd7

`endif
