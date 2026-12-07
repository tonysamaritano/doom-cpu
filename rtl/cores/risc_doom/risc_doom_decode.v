`include "risc_doom_decode.vh"

// Attach an optional unit's decoder to the same instruction bus. In a
// base-only elaboration its claim and control inputs are unused.
module risc_doom_decode
    #(parameter ENABLE_EXTENSION = 0, ENABLE_DFIX = 0, ENABLE_DSPOT = 0,
                ENABLE_DLBUX = 0)
    (input wire [31 : 0] instruction,
     input wire extension_claim,
     input wire [3 : 0] extension_operation,
     output wire [3 : 0] unit_class, operation,
     output wire [4 : 0] rd, rs1, rs2,
     output wire [31 : 0] immediate);
    wire [3 : 0] base_class, base_operation;
    risc_doom_base_decode base(.instruction(instruction),
                               .unit_class(base_class),
                               .operation(base_operation),
                               .rd(rd),
                               .rs1(rs1),
                               .rs2(rs2),
                               .immediate(immediate));

    wire [3 : 0] regular_class, regular_operation;
    generate
        if (ENABLE_EXTENSION != 0)
        begin : with_extension
            wire selected = instruction[0] && instruction[6 : 5] == 2'b11 &&
                            extension_claim;
            assign regular_class = selected ? `RD_CLASS_EXT : base_class;
            assign regular_operation =
                       selected ? extension_operation : base_operation;
        end
        else
        begin : base_only
            assign regular_class = base_class;
            assign regular_operation = base_operation;
        end
        if (ENABLE_DFIX != 0 || ENABLE_DSPOT != 0 || ENABLE_DLBUX != 0)
        begin : with_d
            wire [3 : 0] d_class, d_operation;
            risc_doom_d_decode #(.ENABLE_DFIX(ENABLE_DFIX),
                                 .ENABLE_DSPOT(ENABLE_DSPOT),
                                 .ENABLE_DLBUX(ENABLE_DLBUX))
                d(.instruction(instruction),
                  .unit_class(d_class),
                  .operation(d_operation));
            wire claimed = d_class != `RD_CLASS_ILLEGAL;
            assign unit_class = claimed ? d_class : regular_class;
            assign operation = claimed ? d_operation : regular_operation;
        end
        else
        begin : without_d
            assign unit_class = regular_class;
            assign operation = regular_operation;
        end
    endgenerate
endmodule
