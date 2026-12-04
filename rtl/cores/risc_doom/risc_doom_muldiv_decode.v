`include "risc_doom_muldiv_ops.vh"

module risc_doom_muldiv_decode
    (input wire [31 : 0] instruction,
     output wire claim,
     output reg [2 : 0] operation);
    assign claim =
               instruction[6 : 0] == 7'b1100001 && instruction[31 : 25] == 0;
    always @*
    begin
        case (instruction[14 : 12])
            3'b000:
                operation = `RISC_DOOM_MULDIV_MUL;
            3'b001:
                operation = `RISC_DOOM_MULDIV_MULH;
            3'b010:
                operation = `RISC_DOOM_MULDIV_MULHSU;
            3'b011:
                operation = `RISC_DOOM_MULDIV_MULHU;
            3'b100:
                operation = `RISC_DOOM_MULDIV_DIV;
            3'b101:
                operation = `RISC_DOOM_MULDIV_DIVU;
            3'b110:
                operation = `RISC_DOOM_MULDIV_REM;
            3'b111:
                operation = `RISC_DOOM_MULDIV_REMU;
            default:
                operation = 0;
        endcase
    end
endmodule
