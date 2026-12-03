#include "Vrisc_doom_regfile.h"
#include "verilated_cov.h"
#include <array>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <random>

int main(int argc, char **argv)
{
    if (argc != 2)
        return 2;
    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_regfile dut(&context);
    std::array<uint32_t, 32> expected{};
    auto read = [&](unsigned a, unsigned b)
    {
        dut.rs1 = a;
        dut.rs2 = b;
        dut.eval();
        if (dut.lhs != expected[a] || dut.rhs != expected[b])
        {
            std::cerr << "clk=" << +dut.clk << " rs1=r" << a << " rs2=r" << b
                      << " rd=r" << +dut.rd << " we=" << +dut.write_enable
                      << std::hex << " expected " << expected[a] << "/"
                      << expected[b] << " got " << dut.lhs << "/" << dut.rhs
                      << '\n';
            std::exit(1);
        }
    };

    dut.clk = 0;
    dut.write_enable = 1;
    dut.rd = 0;
    dut.write_data = 0xffffffffu;
    read(0, 0);
    // Initialize through the write port before reading any writable register.
    for (unsigned d = 1; d < 32; ++d)
    {
        dut.rd = d;
        dut.write_data = 0x9e3779b9u * d;
        dut.eval();
        dut.clk = 1;
        expected[d] = dut.write_data;
        read(d, d);
        dut.clk = 0;
        dut.eval();
    }

    auto sweep = [&]()
    {
        for (unsigned a = 0; a < 32; ++a)
            for (unsigned b = 0; b < 32; ++b)
                read(a, b);
    };
    sweep();

    auto cycle = [&](unsigned d, uint32_t data, bool enable)
    {
        dut.rd = d;
        dut.write_data = data;
        dut.write_enable = enable;
        read(d, d);
        dut.clk = 1;
        if (enable && d != 0)
            expected[d] = data;
        read(d, d);

        // An enabled write with fresh inputs must wait for the next rising
        // edge.
        const unsigned neighbor = (d + 1) % 32;
        dut.rd = neighbor;
        dut.write_enable = 1;
        dut.write_data = ~expected[neighbor];
        read(neighbor, d);
        dut.clk = 0;
        read(d, neighbor);
    };

    for (unsigned d = 0; d < 32; ++d)
    {
        cycle(d, 0, true);
        cycle(d, 0xffffffffu, true);
        cycle(d, 0, false);
        cycle(d, 0, true);
        sweep();
    }

    std::mt19937 rng(0x5eed);
    for (unsigned n = 0; n < 4096; ++n)
    {
        const unsigned d = rng() % 32;
        const uint32_t data = rng();
        cycle(d, data, (rng() & 1) != 0);
        read(n % 32, (n / 32) % 32);
    }
    sweep();
    dut.final();
    context.coveragep()->write(argv[1]);
}
