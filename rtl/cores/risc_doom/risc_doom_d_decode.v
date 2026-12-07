`include "risc_doom_decode.vh"
`include "risc_doom_muldiv_ops.vh"

// The Tier 1 functions share an encoding family and select existing
// execution paths by unit and operation.
module risc_doom_d_decode
    #(parameter ENABLE_DFIX = 0, ENABLE_DSPOT = 0, ENABLE_DLBUX = 0)
    (input wire [31 : 0] instruction,
     output reg [3 : 0] unit_class, operation);
    always @*
    begin
        unit_class = `RD_CLASS_ILLEGAL;
        operation = 4'd0;
        if (instruction[6 : 0] == 7'h63 && instruction[31 : 25] == 0)
        begin
            case (instruction[14 : 12])
                3'd0:
                    if (ENABLE_DFIX != 0)
                        {unit_class, operation} = {`RD_CLASS_EXT,
                                                   `RISC_DOOM_MULDIV_FIXMUL};
                3'd1:
                    if (ENABLE_DFIX != 0)
                        {unit_class, operation} = {`RD_CLASS_EXT,
                                                   `RISC_DOOM_MULDIV_FIXDIV};
                3'd2:
                    if (ENABLE_DSPOT != 0 && instruction[24 : 20] == 0)
                        unit_class = `RD_CLASS_SPOT;
                3'd3:
                    if (ENABLE_DLBUX != 0)
                        {unit_class, operation} = {`RD_CLASS_LOAD, `RD_OP_LBUX};
                default:
                    ;
            endcase
        end
    end
endmodule
