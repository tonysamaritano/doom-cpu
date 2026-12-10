// Process-independent bond pad cells. A physical platform replaces each
// module with its pad-library cell; elsewhere they are plain buffers.
module chip_pad_input
    (input wire pad,
     output wire core);
    assign core = pad;
endmodule

module chip_pad_output
    (input wire core,
     output wire pad);
    assign pad = core;
endmodule
