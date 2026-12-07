`include "risc_doom_decode.vh"
`include "risc_doom_alu_ops.vh"
`include "risc_doom_lsu_ops.vh"

// Operand indices are raw register-file addresses. Consume only the operands
// named by the decoded instruction. ILLEGAL has no architectural side effects.
module risc_doom_base_decode
    (input wire [31 : 0] instruction,
     output reg [3 : 0] unit_class, operation,
     output wire [4 : 0] rd, rs1, rs2,
     output reg [31 : 0] immediate);
    assign rd = instruction[11 : 7];
    assign rs1 = instruction[19 : 15];
    assign rs2 = instruction[24 : 20];

    always @*
    begin
        casez (instruction)
            32'b0000000_?????_?????_000_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_ADD}; // add
            32'b0000000_?????_?????_001_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_SUB}; // sub
            32'b0000000_?????_?????_010_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_AND}; // and
            32'b0000000_?????_?????_011_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_OR}; // or
            32'b0000000_?????_?????_100_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_XOR}; // xor
            32'b0000000_?????_?????_101_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_SLL}; // sll
            32'b0000000_?????_?????_110_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_SRL}; // srl
            32'b0000000_?????_?????_111_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_SRA}; // sra
            32'b0000001_?????_?????_000_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_SLT}; // slt
            32'b0000001_?????_?????_001_?????_0000001:
                {unit_class, operation} = {`RD_CLASS_ALU,
                                           `RISC_DOOM_ALU_SLTU}; // sltu
            32'b???????_?????_?????_000_?????_0000011:
                {unit_class, operation} = {`RD_CLASS_ALUI,
                                           `RISC_DOOM_ALU_ADD}; // addi
            32'b???????_?????_?????_010_?????_0000011:
                {unit_class, operation} = {`RD_CLASS_ALUI,
                                           `RISC_DOOM_ALU_AND}; // andi
            32'b???????_?????_?????_011_?????_0000011:
                {unit_class, operation} = {`RD_CLASS_ALUI,
                                           `RISC_DOOM_ALU_OR}; // ori
            32'b???????_?????_?????_100_?????_0000011:
                {unit_class, operation} = {`RD_CLASS_ALUI,
                                           `RISC_DOOM_ALU_XOR}; // xori
            32'b0000000_?????_?????_101_?????_0000011:
                {unit_class, operation} = {`RD_CLASS_ALUI,
                                           `RISC_DOOM_ALU_SLL}; // slli
            32'b0000000_?????_?????_110_?????_0000011:
                {unit_class, operation} = {`RD_CLASS_ALUI,
                                           `RISC_DOOM_ALU_SRL}; // srli
            32'b0000000_?????_?????_111_?????_0000011:
                {unit_class, operation} = {`RD_CLASS_ALUI,
                                           `RISC_DOOM_ALU_SRA}; // srai
            32'b???????_?????_?????_???_?????_0000101:
                {unit_class, operation} = {`RD_CLASS_UPPER, `RD_OP_LUI}; // lui
            32'b???????_?????_?????_???_?????_0000111:
                {unit_class, operation} = {`RD_CLASS_UPPER,
                                           `RD_OP_AUIPC}; // auipc
            32'b???????_?????_?????_000_?????_0001001:
                {unit_class, operation} = {`RD_CLASS_LOAD,
                                           `RISC_DOOM_LSU_BYTE}; // lb
            32'b???????_?????_?????_001_?????_0001001:
                {unit_class, operation} = {`RD_CLASS_LOAD,
                                           `RISC_DOOM_LSU_HALF}; // lh
            32'b???????_?????_?????_010_?????_0001001:
                {unit_class, operation} = {`RD_CLASS_LOAD,
                                           `RISC_DOOM_LSU_WORD}; // lw
            32'b???????_?????_?????_011_?????_0001001:
                {unit_class, operation} = {`RD_CLASS_LOAD,
                                           `RISC_DOOM_LSU_BYTE_UNSIGNED}; // lbu
            32'b???????_?????_?????_100_?????_0001001:
                {unit_class, operation} = {`RD_CLASS_LOAD,
                                           `RISC_DOOM_LSU_HALF_UNSIGNED}; // lhu
            32'b???????_?????_?????_000_?????_0001011:
                {unit_class, operation} = {`RD_CLASS_STORE,
                                           `RISC_DOOM_LSU_BYTE}; // sb
            32'b???????_?????_?????_001_?????_0001011:
                {unit_class, operation} = {`RD_CLASS_STORE,
                                           `RISC_DOOM_LSU_HALF}; // sh
            32'b???????_?????_?????_010_?????_0001011:
                {unit_class, operation} = {`RD_CLASS_STORE,
                                           `RISC_DOOM_LSU_WORD}; // sw
            32'b???????_?????_?????_000_?????_0001101:
                {unit_class, operation} = {`RD_CLASS_BRANCH, `RD_OP_BEQ}; // beq
            32'b???????_?????_?????_001_?????_0001101:
                {unit_class, operation} = {`RD_CLASS_BRANCH, `RD_OP_BNE}; // bne
            32'b???????_?????_?????_010_?????_0001101:
                {unit_class, operation} = {`RD_CLASS_BRANCH, `RD_OP_BLT}; // blt
            32'b???????_?????_?????_011_?????_0001101:
                {unit_class, operation} = {`RD_CLASS_BRANCH, `RD_OP_BGE}; // bge
            32'b???????_?????_?????_100_?????_0001101:
                {unit_class, operation} = {`RD_CLASS_BRANCH,
                                           `RD_OP_BLTU}; // bltu
            32'b???????_?????_?????_101_?????_0001101:
                {unit_class, operation} = {`RD_CLASS_BRANCH,
                                           `RD_OP_BGEU}; // bgeu
            32'b???????_?????_?????_???_?????_0001111:
                {unit_class, operation} = {`RD_CLASS_JUMP, `RD_OP_JAL}; // jal
            32'b???????_?????_?????_000_?????_0010001:
                {unit_class, operation} = {`RD_CLASS_JUMP, `RD_OP_JALR}; // jalr
            32'b0000000_000??_00000_000_?????_0010011,
                32'b0000000_00100_00000_000_?????_0010011:
                {unit_class, operation} = {`RD_CLASS_SYSTEM,
                                           `RD_OP_CSRR}; // csrr
            32'b0000000_0000?_?????_001_00000_0010011,
                32'b0000000_00100_?????_001_00000_0010011:
                {unit_class, operation} = {`RD_CLASS_SYSTEM,
                                           `RD_OP_CSRW}; // csrw
            32'b0000000_00000_00000_010_00000_0010011:
                {unit_class, operation} = {`RD_CLASS_SYSTEM,
                                           `RD_OP_TRET}; // tret
            default:
                {unit_class, operation} = {`RD_CLASS_ILLEGAL, 4'd0};
        endcase
    end

    wire [31 : 0] imm_i = {{20{instruction[31]}}, instruction[31 : 20]};
    wire [31 : 0] imm_s = {{20{instruction[31]}},
                           instruction[31 : 25],
                           instruction[11 : 7]};
    always @*
    begin
        case (unit_class)
            // Legal immediate shifts have [31:25] zero, so imm_i is the shift
            // count.
            `RD_CLASS_ALUI, `RD_CLASS_LOAD:
                immediate = imm_i;
            `RD_CLASS_STORE:
                immediate = imm_s;
            `RD_CLASS_BRANCH:
                immediate = imm_s << 1;
            `RD_CLASS_UPPER:
                immediate = {instruction[31 : 12], 12'b0};
            `RD_CLASS_JUMP:
                immediate =
                    operation[0]
                        ? imm_i
                        : {{11{instruction[31]}}, instruction[31 : 12], 1'b0};
            `RD_CLASS_SYSTEM:
                immediate = {20'b0, instruction[31 : 20]};
            default:
                immediate = 32'b0;
        endcase
    end
endmodule
