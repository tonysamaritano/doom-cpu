#pragma once
#include <cstdint>

namespace rd
{
// The decoded ROM uses eight bytes per instruction. Displacements are in bytes.
enum class Op : uint8_t
{
    Illegal,
    Add,
    Sub,
    And,
    Or,
    Xor,
    Sll,
    Srl,
    Sra,
    Slt,
    Sltu,
    Addi,
    Andi,
    Ori,
    Xori,
    Slli,
    Srli,
    Srai,
    Lui,
    Auipc,
    Lb,
    Lh,
    Lw,
    Lbu,
    Lhu,
    Sb,
    Sh,
    Sw,
    Beq,
    Bne,
    Blt,
    Bge,
    Bltu,
    Bgeu,
    Jal,
    Jalr,
    Csrr,
    Csrw,
    Tret,
    Mul,
    Mulh,
    Mulhsu,
    Mulhu,
    Div,
    Divu,
    Rem,
    Remu,
    Fixmul,
    Fixdiv,
    Spot,
    Lbux
};

struct Instruction
{
    Op op;
    uint8_t rd, rs1, rs2;
    uint32_t immediate;
};
struct Features
{
    bool multiply;
    bool dfix;
    bool dspot;
    bool dlbux;
};
Instruction decode(uint32_t word, Features features);
} // namespace rd
