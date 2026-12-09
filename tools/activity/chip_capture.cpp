#include "Vchip_capture_top.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

#include <array>
#include <cstdint>
#include <iostream>

int main(int argc, char **argv)
{
    if (argc != 2)
    {
        std::cerr << "Usage: chip capture.vcd\n";
        return 1;
    }

    // Prove the SRAM path exercised by the trace. TX stays idle if the loaded
    // word differs from the stored word, then starts sending 'U' on success.
    // RD32I machine words in ROM address order.
    constexpr std::array<uint32_t, 9> rom = {
        0x10000085, // lui r1, 0x10000 (SRAM)
        0x05500103, // addi r2, r0, 'U'
        0x0020a00b, // sw r2, 0(r1)
        0x0000a189, // lw r3, 0(r1)
        0x0021940d, // bne r3, r2, skip UART
        0x40000205, // lui r4, 0x40000 (UART)
        0x0032000b, // sb r3, 0(r4)
        0x0000000f, // loop
        0x0000000f, // skip UART: loop
    };
    Verilated::traceEverOn(true);
    Vchip_capture_top chip;
    VerilatedVcdC trace;
    chip.trace(&trace, 2);
    trace.open(argv[1]);
    chip.rx = 1;
    bool txStarted = false;
    for (unsigned tick = 0; tick < 80; ++tick)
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
        txStarted |= !chip.reset && !chip.tx;
        trace.dump(tick);
    }
    chip.final();
    trace.close();
    if (!txStarted || chip.halted)
    {
        std::cerr
            << "Chip did not complete the SRAM round trip and start UART TX\n";
        return 1;
    }
    std::cout << "Captured 40 cycles from reset through SRAM round trip and "
                 "UART TX\n";
}
