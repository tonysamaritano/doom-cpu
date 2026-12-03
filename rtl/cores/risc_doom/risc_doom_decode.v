`include "risc_doom_decode.vh"

// Attach an optional unit's decoder to the same instruction bus. In a
// base-only elaboration its claim and control inputs are unused.
module risc_doom_decode
    #(parameter ENABLE_EXTENSION = 0)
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

    generate
        if (ENABLE_EXTENSION != 0)
        begin : with_extension
            wire selected = instruction[0] && instruction[6 : 5] == 2'b11 &&
                            extension_claim;
            assign unit_class = selected ? `RD_CLASS_EXT : base_class;
            assign operation = selected ? extension_operation : base_operation;
        end
        else
        begin : base_only
            assign unit_class = base_class;
            assign operation = base_operation;
        end
    endgenerate
endmodule
