// Exercise the mapped chip through its ROM pins. The last pixel gates UART TX.
#include "Vchip_capture_top.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdint>
#include <iostream>
#include <vector>

static std::vector<uint32_t> program()
{
    std::vector<uint32_t> words;
    auto immediate = [&](uint32_t rd, uint32_t value)
    {
        words.push_back(((value + 2048) & 0xfffff000u) | rd << 7 | 5);
        if (value & 4095)
            words.push_back(value << 20 | rd << 15 | rd << 7 | 3);
    };
    auto store = [&](unsigned rs, unsigned base, unsigned offset)
    {
        words.push_back((offset >> 5) << 25 | rs << 20 | base << 15 |
                        (offset & 31) << 7 | 0x200b);
    };
    immediate(1, 0x10000000); // colormap at SRAM base
    immediate(4, 0x40000000); // MMIO
    immediate(2, 0x55443322);
    store(2, 1, 0);
    immediate(2, 0x03020100);
    for (unsigned i = 0; i < 16; i += 4)
        store(2, 1, 256 + i);
    immediate(2, 0x10001000);
    store(2, 4, 0x40); // destination
    immediate(2, 15);
    store(2, 4, 0x44); // count minus one
    store(0, 4, 0x48); // initial fraction
    immediate(2, 1u << 16);
    store(2, 4, 0x4c); // step by one texel
    immediate(2, 0x10000100);
    store(2, 4, 0x50);
    store(1, 4, 0x58);           // column GO
    words.push_back(0x05c22189); // lw r3, STATUS(r4)
    words.push_back(0xfe019f0d); // bne r3, r0, -4
    immediate(1, 0x10001000 + 15 * 320);
    words.push_back(0x0000a189); // lw r3, 0(r1)
    immediate(2, 0x55);
    words.push_back(0x0021940d); // bne r3, r2, skip UART
    words.push_back(0x0032000b); // sb r3, 0(r4)
    words.push_back(0x0000000f);
    return words;
}

int main(int argc, char **argv)
{
    if (argc != 2)
        return 1;
    const auto rom = program();
    Verilated::traceEverOn(true);
    Vchip_capture_top chip;
    VerilatedVcdC trace;
    chip.trace(&trace, 2);
    trace.open(argv[1]);
    chip.rx = 1;
    bool success = false;
    for (unsigned tick = 0; tick < 640; ++tick)
    {
        chip.reset = tick < 4;
        chip.clk = tick & 1;
        chip.eval();
        if (!chip.clk)
        {
            const auto address = chip.rom_address;
            chip.rom_data = address < rom.size() ? rom[address] : 0;
            chip.eval();
        }
        if (!chip.reset && !chip.tx && !success)
        {
            std::cout << "Last pixel checked, TX started at tick " << tick
                      << '\n';
            success = true;
        }
        trace.dump(tick);
    }
    chip.final();
    trace.close();
    if (!success || chip.halted)
    {
        std::cerr << "TP1 did not confirm the column, ROM word "
                  << chip.rom_address << '\n';
        return 1;
    }
}
