#include "instruction.h"

namespace rd
{
static uint32_t extend(uint32_t value, unsigned bits)
{
    const uint32_t sign = 1u << (bits - 1);
    return (value ^ sign) - sign;
}

Instruction decode(uint32_t word, Features features)
{
    const auto rd = static_cast<uint8_t>((word >> 7) & 31);
    const auto rs1 = static_cast<uint8_t>((word >> 15) & 31);
    const auto rs2 = static_cast<uint8_t>((word >> 20) & 31);
    const unsigned fn = (word >> 12) & 7, upper = word >> 25;
    const uint32_t imm = extend(word >> 20, 12);
    const uint32_t split = extend((upper << 5) | rd, 12);
    using enum Op;
    switch (word & 127)
    {
    case 0x01:
    {
        constexpr Op ops[] = {Add, Sub, And, Or, Xor, Sll, Srl, Sra, Slt, Sltu};
        const unsigned index = (upper << 3) | fn;
        if (index < 10)
            return {ops[index], rd, rs1, rs2, 0};
        break;
    }
    case 0x03:
    {
        constexpr Op ops[] = {Addi, Illegal, Andi, Ori, Xori, Slli, Srli, Srai};
        if (fn != 1 && (fn < 5 || !upper))
            return {ops[fn], rd, rs1, rs2, imm};
        break;
    }
    case 0x05:
        return {Lui, rd, 0, 0, word & 0xfffff000u};
    case 0x07:
        return {Auipc, rd, 0, 0, word & 0xfffff000u};
    case 0x09:
    {
        constexpr Op ops[] = {Lb, Lh, Lw, Lbu, Lhu};
        if (fn < 5)
            return {ops[fn], rd, rs1, 0, imm};
        break;
    }
    case 0x0b:
    {
        constexpr Op ops[] = {Sb, Sh, Sw};
        if (fn < 3)
            return {ops[fn], 0, rs1, rs2, split};
        break;
    }
    case 0x0d:
    {
        constexpr Op ops[] = {Beq, Bne, Blt, Bge, Bltu, Bgeu};
        if (fn < 6)
            return {ops[fn], 0, rs1, rs2, split * 2};
        break;
    }
    case 0x0f:
        return {Jal, rd, 0, 0, extend(word >> 12, 20) * 2};
    case 0x11:
        if (!fn)
            return {Jalr, rd, rs1, 0, imm};
        break;
    case 0x13:
        if (fn == 0 && !rs1 && imm < 5)
            return {Csrr, rd, 0, 0, imm};
        if (fn == 1 && !rd && (imm < 2 || imm == 4))
            return {Csrw, 0, rs1, 0, imm};
        if (word == 0x2013)
            return {Tret, 0, 0, 0, word};
        break;
    case 0x63:
        if (!upper)
        {
            if (fn < 2 && features.dfix)
                return {fn == 0 ? Fixmul : Fixdiv, rd, rs1, rs2, 0};
            if (fn == 2 && !rs2 && features.dspot)
                return {Spot, rd, rs1, 0, 0};
            if (fn == 3 && features.dlbux)
                return {Lbux, rd, rs1, rs2, 0};
        }
        break;
    case 0x61:
    {
        constexpr Op ops[] = {Mul, Mulh, Mulhsu, Mulhu, Div, Divu, Rem, Remu};
        if (features.multiply && !upper)
            return {ops[fn], rd, rs1, rs2, 0};
        break;
    }
    }
    return {Illegal, 0, 0, 0, word};
}
} // namespace rd
