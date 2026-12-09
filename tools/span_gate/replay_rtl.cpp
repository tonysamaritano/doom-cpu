#include "Vtexel_pipeline_v1.h"
#include "Vtexel_pipeline_v1___024root.h"
#include <array>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <vector>

int main(int argc, char **argv)
{
    if (argc != 3)
        return 1;
    std::ifstream program(argv[1]);
    std::ifstream expected(argv[2]);
    Vtexel_pipeline_v1 dut;
    auto &top = *dut.rootp;
    std::vector<uint32_t> ram(1u << 21);
    unsigned matched = 0, spans = 0, walls = 0, clocks = 0;
    auto ram_word = [&](uint32_t address) -> uint32_t &
    {
        if (address < 0x10000000u || address >= 0x10800000u || address % 4)
            std::abort();
        return ram[(address - 0x10000000u) / 4];
    };
    const auto cycle = [&]()
    {
        dut.clk = 0;
        dut.sram_req_ready = 1;
        dut.eval();
        if (++clocks > 20000000)
            std::abort();
        if (top.texel_pipeline_v1__DOT__pixel_command_valid &&
            top.texel_pipeline_v1__DOT__pixel_ready)
        {
            std::array<uint32_t, 7> got{
                top.texel_pipeline_v1__DOT__pixel_command_column,
                top.texel_pipeline_v1__DOT__pixel_command_dest,
                top.texel_pipeline_v1__DOT__pixel_command_count,
                top.texel_pipeline_v1__DOT__pixel_command_pos,
                top.texel_pipeline_v1__DOT__pixel_command_step,
                top.texel_pipeline_v1__DOT__pixel_command_source,
                top.texel_pipeline_v1__DOT__pixel_command_cmap};
            if (top.texel_pipeline_v1__DOT__pixel_error)
                std::abort();
            for (const auto value : got)
            {
                uint32_t reference = 0;
                if (!(expected >> reference) || reference != value)
                {
                    std::cerr << "Command " << matched << " mismatch, got ";
                    for (const auto field : got)
                        std::cerr << std::hex << field << ' ';
                    std::cerr << "first different expected value " << reference
                              << '\n';
                    std::exit(1);
                }
            }
            ++matched;
            if (got[0])
                ++walls;
            else
                ++spans;
        }
        const bool read = dut.sram_req_valid && !dut.sram_req_write;
        const uint32_t data = read ? ram_word(dut.sram_req_addr) : 0;
        if (dut.sram_req_valid && dut.sram_req_write)
        {
            auto &word = ram_word(dut.sram_req_addr);
            for (unsigned lane = 0; lane < 4; ++lane)
                if (dut.sram_req_mask & (1u << lane))
                {
                    const auto mask = 255u << (8 * lane);
                    word = (word & ~mask) | (dut.sram_req_data & mask);
                }
        }
        const bool ready = dut.mmio_req_ready;
        dut.clk = 1;
        dut.eval();
        dut.sram_rsp_valid = read;
        dut.sram_rsp_data = data;
        return ready;
    };
    dut.reset = 1;
    dut.mmio_req_valid = 0;
    dut.sram_rsp_valid = 0;
    cycle();
    dut.reset = 0;
    char op;
    while (program >> op)
    {
        if (op == 'F')
        {
            while (dut.sim_busy)
                cycle();
            if (top.texel_pipeline_v1__DOT__sticky_error)
            {
                std::cerr << "TP1 sticky error, " << matched
                          << " matched commands\n";
                return 1;
            }
            continue;
        }
        uint32_t address, data;
        program >> address >> data;
        if (op == 'W')
            ram_word(address) = data;
        else if (op == 'M')
        {
            dut.mmio_req_valid = 1;
            dut.mmio_req_write = 1;
            dut.mmio_req_mask = 15;
            dut.mmio_req_addr = address;
            dut.mmio_req_data = data;
            while (!cycle())
            {
            }
            dut.mmio_req_valid = 0;
        }
    }
    uint32_t extra;
    if (!spans || !walls || expected >> extra)
    {
        std::cerr << "Missing commands; matched " << matched << '\n';
        return 1;
    }
    std::cout << "TP1 matched " << spans << " spans and " << walls
              << " wall columns in " << clocks << " replay cycles.\n";
}
