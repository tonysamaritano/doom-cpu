`include "risc_doom_alu_ops.vh"

module risc_doom_alu
    (input wire [3 : 0] operation,
     input wire [31 : 0] lhs,
     input wire [31 : 0] rhs,
     output reg [31 : 0] result,
     output reg supported);

    always @*
    begin
        supported = 1'b1;
        case (operation)
            `RISC_DOOM_ALU_ADD:
                result = lhs + rhs;
            `RISC_DOOM_ALU_SUB:
                result = lhs - rhs;
            `RISC_DOOM_ALU_AND:
                result = lhs & rhs;
            `RISC_DOOM_ALU_OR:
                result = lhs | rhs;
            `RISC_DOOM_ALU_XOR:
                result = lhs ^ rhs;
            `RISC_DOOM_ALU_SLL:
                result = lhs << rhs[4 : 0];
            `RISC_DOOM_ALU_SRL:
                result = lhs >> rhs[4 : 0];
            `RISC_DOOM_ALU_SRA:
                result = $signed(lhs) >>> rhs[4 : 0];
            `RISC_DOOM_ALU_SLT:
                result = {31'b0, $signed(lhs) < $signed(rhs)};
            `RISC_DOOM_ALU_SLTU:
                result = {31'b0, lhs < rhs};
            default: begin
                result = 32'b0;
                supported = 1'b0;
            end
        endcase
    end
endmodule
