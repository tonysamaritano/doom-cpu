`include "risc_doom_decode.vh"
`include "risc_doom_alu_ops.vh"

// Compute the value that travels with the instruction into MEM. For a
// transfer this is the target, for memory the effective address, for CSRW
// the new CSR value, and for an illegal word the trap detail.
module risc_doom_core_ex
    #(parameter ENABLE_DSPOT = 0, ENABLE_DLBUX = 0, JAL_TARGET = 0)
    (input wire [3 : 0] unit_class, operation,
     input wire [31 : 0] pc, lhs, rhs, immediate,
     output wire [31 : 0] value,
     output wire taken);
    reg [31 : 0] a, b;
    reg [3 : 0] alu_op;
    wire [31 : 0] result, offset;
    reg [31 : 0] base_value;
    risc_doom_alu alu(.lhs(a),
                      .rhs(b),
                      .operation(alu_op),
                      .result(result),
                      .supported());

    wire [31 : 0] jal_base;
    generate
        if (JAL_TARGET != 0)
            assign jal_base = 0;
        else
            assign jal_base = pc;
        if (ENABLE_DLBUX != 0)
        begin : with_indexed_load
            assign offset = (unit_class == `RD_CLASS_LOAD &&
                             operation == `RD_OP_LBUX)
                                ? rhs
                                : immediate;
        end
        else
        begin : without_indexed_load
            assign offset = immediate;
        end
        if (ENABLE_DSPOT != 0)
        begin : with_spot
            assign value = unit_class == `RD_CLASS_SPOT
                               ? {20'b0, lhs[15 : 10], lhs[31 : 26]}
                               : base_value;
        end
        else
        begin : without_spot
            assign value = base_value;
        end
    endgenerate

    always @*
    begin
        a = lhs;
        b = offset;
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
                a = operation == `RD_OP_JAL ? jal_base : lhs;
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
    // Compare registered operands directly. The branch decision must not
    // wait for the ALU operand and operation selection.
    wire unsigned_compare =
             operation == `RD_OP_BLTU || operation == `RD_OP_BGEU;
    wire equal = lhs == rhs;
    wire less = {lhs[31] ^ !unsigned_compare, lhs[30 : 0]} <
                {rhs[31] ^ !unsigned_compare, rhs[30 : 0]};
    reg condition;
    always @*
    begin
        case (operation)
            `RD_OP_BEQ:
                condition = equal;
            `RD_OP_BNE:
                condition = !equal;
            `RD_OP_BLT, `RD_OP_BLTU:
                condition = less;
            default:
                condition = !less;
        endcase
        case (unit_class)
            `RD_CLASS_BRANCH:
                base_value =
                    immediate; // Absolute branch target registered by decode.
            `RD_CLASS_SYSTEM, `RD_CLASS_ILLEGAL:
                base_value = lhs;
            default:
                base_value = result;
        endcase
    end
    assign taken = unit_class == `RD_CLASS_JUMP ||
                   (unit_class == `RD_CLASS_BRANCH && condition);
endmodule
