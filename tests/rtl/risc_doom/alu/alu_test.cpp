#include "Vrisc_doom_alu.h"
#include "verilated_cov.h"

#include <array>
#include <cstdint>
#include <iostream>
#include <random>
#include <string_view>

namespace
{
constexpr std::array<std::string_view, 16> names = {
    "ADD", "SUB",  "AND",    "OR",     "XOR",    "SLL",    "SRL",    "SRA",
    "SLT", "SLTU", "unused", "unused", "unused", "unused", "unused", "unused"};

uint32_t reference(unsigned op, uint32_t lhs, uint32_t rhs)
{
    constexpr uint32_t sign = 0x80000000u;
    const unsigned shift = rhs & 31u;
    switch (op)
    {
    case 0:
        return lhs + rhs;
    case 1:
        return lhs - rhs;
    case 2:
        return lhs & rhs;
    case 3:
        return lhs | rhs;
    case 4:
        return lhs ^ rhs;
    case 5:
        return lhs << shift;
    case 6:
        return lhs >> shift;
    // Complement before and after a logical shift to fill with ones.
    case 7:
        return lhs & sign ? ~(~lhs >> shift) : lhs >> shift;
    // Flipping the sign bit maps signed order onto unsigned order.
    case 8:
        return (lhs ^ sign) < (rhs ^ sign);
    case 9:
        return lhs < rhs;
    default:
        return 0;
    }
}

bool check(Vrisc_doom_alu &alu, unsigned op, uint32_t lhs, uint32_t rhs)
{
    alu.operation = op;
    alu.lhs = lhs;
    alu.rhs = rhs;
    alu.eval();
    const auto expected = reference(op, lhs, rhs);
    if (alu.result == expected && alu.supported == (op < 10))
        return true;
    std::cerr << names[op] << " (selector " << op << "), hex lhs=" << std::hex
              << lhs << " rhs=" << rhs << ": expected " << expected << ", got "
              << alu.result << '\n';
    return false;
}

bool run(Vrisc_doom_alu &alu, std::string_view suite)
{
    constexpr std::array<uint32_t, 12> edges = {
        0,          1,          31,         32,         33,         0x7ffffffe,
        0x7fffffff, 0x80000000, 0x80000001, 0xffffffff, 0x55555555, 0xaaaaaaaa};
    if (suite == "edges")
    {
        // Keep the selector fixed while changing operands, including ties.
        for (unsigned op = 0; op < names.size(); ++op)
            for (auto lhs : edges)
                for (auto rhs : edges)
                    if (!check(alu, op, lhs, rhs))
                        return false;
        return true;
    }
    if (suite == "bits")
    {
        for (unsigned bit = 0; bit < 32; ++bit)
        {
            const uint32_t one = uint32_t{1} << bit;
            // Carry and borrow across every boundary; exercise each bit in
            // isolation.
            for (unsigned op = 0; op < names.size(); ++op)
                if (!check(alu, op, one - 1, 1) || !check(alu, op, one, 1) ||
                    !check(alu, op, one, ~one) || !check(alu, op, ~one, one))
                    return false;
            for (unsigned op = 5; op <= 7; ++op)
                for (unsigned shift = 0; shift < 32; ++shift)
                    if (!check(alu, op, one, shift) ||
                        !check(alu, op, ~one, shift) ||
                        !check(alu, op, one, 0xffffffe0u | shift) ||
                        !check(alu, op, ~one, 0xffffffe0u | shift))
                        return false;
        }
        return true;
    }
    if (suite == "random")
    {
        std::mt19937 random(0xd00d);
        for (unsigned i = 0; i < 4096; ++i)
        {
            const uint32_t lhs = random();
            const uint32_t rhs = random();
            // Change only the selector, including all unused control patterns.
            for (unsigned op = 0; op < names.size(); ++op)
                if (!check(alu, op, lhs, rhs))
                    return false;
        }
        return true;
    }
    return false;
}
} // namespace

int main(int argc, char **argv)
{
    if (argc != 3)
        return 2;
    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_alu alu(&context);
    const bool passed = run(alu, argv[1]);
    alu.final();
    if (passed)
        context.coveragep()->write(argv[2]);
    return passed ? 0 : 1;
}
