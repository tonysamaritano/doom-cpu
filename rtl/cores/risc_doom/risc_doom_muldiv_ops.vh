`ifndef RISC_DOOM_MULDIV_OPS_VH
`define RISC_DOOM_MULDIV_OPS_VH

// Internal controls shared by decode and the multiply/divide unit.
`define RISC_DOOM_MULDIV_MUL 4'd0
`define RISC_DOOM_MULDIV_MULH 4'd1
`define RISC_DOOM_MULDIV_MULHSU 4'd2
`define RISC_DOOM_MULDIV_MULHU 4'd3
`define RISC_DOOM_MULDIV_DIV 4'd4
`define RISC_DOOM_MULDIV_DIVU 4'd5
`define RISC_DOOM_MULDIV_REM 4'd6
`define RISC_DOOM_MULDIV_REMU 4'd7
`define RISC_DOOM_MULDIV_FIXMUL 4'd8
`define RISC_DOOM_MULDIV_FIXDIV 4'd12

`endif
