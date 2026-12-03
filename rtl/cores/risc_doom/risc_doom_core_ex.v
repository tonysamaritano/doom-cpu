`include "risc_doom_decode.vh"
`include "risc_doom_alu_ops.vh"

// Compute the value that travels with the instruction into MEM. For a
// transfer this is the target, for memory the effective address, for CSRW
// the new CSR value, and for an illegal word the trap detail.
module risc_doom_core_ex
    (input wire [3 : 0] unit_class, operation,
     input wire [31 : 0] pc, lhs, rhs, immediate,
     output reg [31 : 0] value,
     output wire taken);
    reg [31 : 0] a, b;
    reg [3 : 0] alu_op;
    wire [31 : 0] result;
    risc_doom_alu alu(.lhs(a),
                      .rhs(b),
                      .operation(alu_op),
                      .result(result),
                      .supported());

    always @*
    begin
        a = lhs;
        b = immediate;
        alu_op = `RISC_DOOM_ALU_ADD;
        case (unit_class)
            `RD_CLASS_ALU: begin
                b = rhs;
                alu_op = operation;
            end
            `RD_CLASS_ALUI:
                alu_op = operation;
            `RD_CLASS_UPPER:
                a = operation == `RD_OP_LUI ? 32'b0 : pc;
            `RD_CLASS_JUMP:
                a = operation == `RD_OP_JAL ? pc : lhs;
            `RD_CLASS_BRANCH: begin
                b = rhs;
                case (operation)
                    `RD_OP_BLT, `RD_OP_BGE:
                        alu_op = `RISC_DOOM_ALU_SLT;
                    `RD_OP_BLTU, `RD_OP_BGEU:
                        alu_op = `RISC_DOOM_ALU_SLTU;
                    default:
                        alu_op = `RISC_DOOM_ALU_SUB;
                endcase
            end
            default:
                ; // Load/store address addition.
        endcase
    end
    reg condition;
    always @*
    begin
        case (operation)
            `RD_OP_BEQ:
                condition = result == 0;
            `RD_OP_BNE:
                condition = result != 0;
            `RD_OP_BLT, `RD_OP_BLTU:
                condition = result[0];
            default:
                condition = !result[0];
        endcase
        case (unit_class)
            `RD_CLASS_BRANCH:
                value = pc + immediate;
            `RD_CLASS_SYSTEM, `RD_CLASS_ILLEGAL:
                value = lhs;
            default:
                value = result;
        endcase
    end
    assign taken = unit_class == `RD_CLASS_JUMP ||
                   (unit_class == `RD_CLASS_BRANCH && condition);
endmodule
