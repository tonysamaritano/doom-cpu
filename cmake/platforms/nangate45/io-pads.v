// Nangate45 binding for the chip bond pads: RDIO45 abstract pad cells.
module chip_pad_input
    (input wire pad,
     output wire core);
    RDIO45_IN io(.PAD(pad),
                 .Y(core));
endmodule

module chip_pad_output
    (input wire core,
     output wire pad);
    RDIO45_OUT io(.A(core),
                  .PAD(pad));
endmodule
