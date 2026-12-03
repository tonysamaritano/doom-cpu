`ifndef RISC_DOOM_ALU_OPS_VH
`define RISC_DOOM_ALU_OPS_VH

// Internal controls shared by decode and the base ALU.
`define RISC_DOOM_ALU_ADD 4'd0
`define RISC_DOOM_ALU_SUB 4'd1
`define RISC_DOOM_ALU_AND 4'd2
`define RISC_DOOM_ALU_OR 4'd3
`define RISC_DOOM_ALU_XOR 4'd4
`define RISC_DOOM_ALU_SLL 4'd5
`define RISC_DOOM_ALU_SRL 4'd6
`define RISC_DOOM_ALU_SRA 4'd7
`define RISC_DOOM_ALU_SLT 4'd8
`define RISC_DOOM_ALU_SLTU 4'd9

`endif
