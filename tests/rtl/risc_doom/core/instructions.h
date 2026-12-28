#pragma once

#include <cstdint>

namespace rd32
{
constexpr unsigned trap_vector = 0;
constexpr unsigned trap_pc = 1;
constexpr unsigned trap_cause = 2;
constexpr unsigned trap_value = 3;
constexpr unsigned interrupt_enable = 4;
constexpr uint32_t external_interrupt = 0x8000000bu;
constexpr uint32_t tret = 0x2013;

inline uint32_t immediate(unsigned opcode, unsigned op, unsigned rd,
                          unsigned rs1, int value)
{
    return ((static_cast<uint32_t>(value) & 0xfffu) << 20) | (rs1 << 15) |
           (op << 12) | (rd << 7) | opcode;
}

inline uint32_t split_immediate(unsigned opcode, unsigned op, unsigned rs1,
                                unsigned rs2, int value)
{
    const unsigned bits = static_cast<uint32_t>(value) & 0xfffu;
    return ((bits >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (op << 12) |
           ((bits & 31u) << 7) | opcode;
}

inline uint32_t addi(unsigned rd, unsigned rs1, int value)
{
    return immediate(3, 0, rd, rs1, value);
}

inline uint32_t add(unsigned rd, unsigned rs1, unsigned rs2)
{
    return (rs2 << 20) | (rs1 << 15) | (rd << 7) | 1u;
}

inline uint32_t muldiv(unsigned op, unsigned rd, unsigned lhs, unsigned rhs)
{
    return (rhs << 20) | (lhs << 15) | (op << 12) | (rd << 7) | 0x61u;
}

inline uint32_t doom(unsigned op, unsigned rd, unsigned lhs, unsigned rhs)
{
    return (rhs << 20) | (lhs << 15) | (op << 12) | (rd << 7) | 0x63u;
}

inline uint32_t lui(unsigned rd, uint32_t value)
{
    return (value & 0xfffff000u) | (rd << 7) | 5u;
}

inline uint32_t auipc(unsigned rd, uint32_t value)
{
    return (value & 0xfffff000u) | (rd << 7) | 7u;
}

inline uint32_t load(unsigned op, unsigned rd, unsigned rs1, int offset)
{
    return immediate(9, op, rd, rs1, offset);
}

inline uint32_t store(unsigned op, unsigned rs1, unsigned rs2, int offset)
{
    return split_immediate(11, op, rs1, rs2, offset);
}

inline uint32_t branch(unsigned op, unsigned rs1, unsigned rs2,
                       int displacement)
{
    return split_immediate(13, op, rs1, rs2, displacement / 2);
}

inline uint32_t jal(unsigned rd, int displacement)
{
    return (static_cast<uint32_t>(displacement / 2) << 12) | (rd << 7) | 15u;
}

inline uint32_t jalr(unsigned rd, unsigned rs1, int offset)
{
    return immediate(17, 0, rd, rs1, offset);
}

inline uint32_t csrr(unsigned rd, unsigned csr)
{
    return immediate(19, 0, rd, 0, csr);
}

inline uint32_t csrw(unsigned csr, unsigned rs1)
{
    return immediate(19, 1, 0, rs1, csr);
}
} // namespace rd32
