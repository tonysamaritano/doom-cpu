#include "Vrisc_doom_decode.h"
#include "verilated_cov.h"
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <random>
#include <string_view>

namespace
{
struct Decoded
{
    unsigned unit = 0;
    unsigned op = 0;
    uint32_t imm = 0;
};
enum Unit
{
    Illegal,
    Alu,
    AluImm,
    Upper,
    Load,
    Store,
    Branch,
    Jump,
    System,
    Ext
};

uint32_t signExtend(uint32_t value, unsigned bits)
{
    const uint32_t sign = 1u << (bits - 1);
    return (value ^ sign) - sign;
}

// Arithmetic extraction and range checks form an independent oracle for the RTL
// mask table.
Decoded reference(uint32_t word)
{
    const auto low = word & 127;
    const auto f = word >> 12 & 7;
    const auto upper = word >> 25;
    const auto i = word >> 20;
    const auto d = word >> 7 & 31;
    const auto a = word >> 15 & 31;
    const auto split = signExtend(upper * 32 + d, 12);
    switch (low)
    {
    case 1:
        if (upper * 8 + f < 10)
            return {Alu, upper * 8 + f};
        break;
    case 3:
        if (f == 0 || (f >= 2 && f <= 4))
            return {AluImm, f, signExtend(i, 12)};
        if (f >= 5 && i < 32)
            return {AluImm, f, i};
        break;
    case 5:
    case 7:
        return {Upper, (low - 5) / 2, word & 0xfffff000u};
    case 9:
        if (f < 5)
            return {Load, f, signExtend(i, 12)};
        break;
    case 11:
        if (f < 3)
            return {Store, f, split};
        break;
    case 13:
        if (f < 6)
            return {Branch, f, split * 2};
        break;
    case 15:
        return {Jump, 0, 2 * signExtend(word >> 12, 20)};
    case 17:
        if (f == 0)
            return {Jump, 1, signExtend(i, 12)};
        break;
    case 19:
        if (f == 0 && a == 0 && i <= 4)
            return {System, 0, i};
        if (f == 1 && d == 0 && (i < 2 || i == 4))
            return {System, 1, i};
        if (word == 0x2013)
            return {System, 2};
        break;
    }
    return {};
}

void check(Vrisc_doom_decode &dut, uint32_t word, Decoded expected)
{
    dut.instruction = word;
    dut.eval();
    if (dut.unit_class != expected.unit || dut.operation != expected.op ||
        dut.immediate != expected.imm || dut.rd != (word >> 7 & 31) ||
        dut.rs1 != (word >> 15 & 31) || dut.rs2 != (word >> 20 & 31))
    {
        std::cerr << std::hex << "word 0x" << word << ", extension claim/op "
                  << +dut.extension_claim << "/" << +dut.extension_operation
                  << ", expected class/op/imm " << expected.unit << "/"
                  << expected.op << "/" << expected.imm << ", got "
                  << +dut.unit_class << "/" << +dut.operation << "/"
                  << dut.immediate << ", rd/rs1/rs2 " << +dut.rd << "/"
                  << +dut.rs1 << "/" << +dut.rs2 << '\n';
        std::exit(1);
    }
}
} // namespace

int main(int argc, char **argv)
{
    if (argc != 3)
        return 2;
    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_decode dut(&context);
    const bool enabled = std::string_view(argv[1]) == "extension-port";
    dut.extension_claim = 0;
    dut.extension_operation = 0;
    // Hand-assembled examples, including reserved and read-only CSR encodings.
    check(dut, 0x00700083, {AluImm, 0, 7});           // addi r1,r0,7
    check(dut, 0x00500103, {AluImm, 0, 5});           // addi r2,r0,5
    check(dut, 0x00208181, {Alu, 0});                 // add r3,r1,r2
    check(dut, 0xfff00f0d, {Branch, 0, 0xfffffffcu}); // beq r0,r31,-4
    check(dut, 0x8000008f, {Jump, 0, 0xfff00000u});   // jal r1,-1048576
    check(dut, 0x00201013, {});                       // csrw trap_cause,r0
    check(dut, 0x00400093, {System, 0, 4}); // csrr r1,interrupt_enable
    check(dut, 0x00409013, {System, 1, 4}); // csrw interrupt_enable,r1
    check(dut, 0x00002013, {System, 2});    // tret

    auto exercise = [&](uint32_t word, unsigned extensionOp)
    {
        const auto base = reference(word);
        const unsigned family = (word >> 1) & 63;
        const bool canClaim = enabled && (word & 1u) && family >= 48;
        dut.extension_operation = extensionOp;
        for (unsigned claim = 0; claim <= 1; ++claim)
        {
            dut.extension_claim = claim;
            check(dut, word,
                  canClaim && claim ? Decoded{Ext, extensionOp} : base);
        }
    };
    // Sweep all external controls with each major opcode held fixed.
    for (unsigned low = 0; low < 128; ++low)
        for (unsigned op = 0; op < 16; ++op)
            exercise(low, op);

    std::mt19937 wordRng(0xdec0de);
    std::mt19937 portRng(0xe17);
    // Every length/family, sub-operation and upper function combination.
    for (unsigned low = 0; low < 128; ++low)
        for (unsigned f = 0; f < 8; ++f)
            for (unsigned upper = 0; upper < 128; ++upper)
            {
                const uint32_t regs = wordRng() & 0x01ff8f80u;
                const uint32_t word = (upper << 25) | regs | (f << 12) | low;
                exercise(word, portRng() & 15);
            }
    // Every register pair for implemented CSRs. For unknown addresses, zero
    // and all ones cover both canonical and malformed register fields.
    for (unsigned csr = 0; csr < 4096; ++csr)
    {
        const unsigned step = csr <= 4 ? 1 : 31;
        for (unsigned f = 0; f < 8; ++f)
            for (unsigned rs1 = 0; rs1 < 32; rs1 += step)
                for (unsigned rd = 0; rd < 32; rd += step)
                {
                    const uint32_t word = (csr << 20) | (rs1 << 15) |
                                          (f << 12) | (rd << 7) | 0x13u;
                    exercise(word, portRng() & 15);
                }
    }
    for (unsigned i = 0; i < 65536; ++i)
        exercise(wordRng(), portRng() & 15);
    dut.final();
    context.coveragep()->write(argv[2]);
}
