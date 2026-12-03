`ifndef RISC_DOOM_DECODE_VH
`define RISC_DOOM_DECODE_VH

// Decoded classes; the operation number is local to its class.
`define RD_CLASS_ILLEGAL 4'd0
`define RD_CLASS_ALU 4'd1
`define RD_CLASS_ALUI 4'd2
`define RD_CLASS_UPPER 4'd3
`define RD_CLASS_LOAD 4'd4
`define RD_CLASS_STORE 4'd5
`define RD_CLASS_BRANCH 4'd6
`define RD_CLASS_JUMP 4'd7
`define RD_CLASS_SYSTEM 4'd8
`define RD_CLASS_EXT 4'd9

`endif
