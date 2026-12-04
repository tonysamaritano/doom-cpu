#include "Vrisc_doom_soc.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <unistd.h>
#include <vector>

int main(int argc, char **argv)
{
    if (argc > 2)
    {
        std::fputs("Usage: boot_ok_sim [boot.bin]\n", stderr);
        return 1;
    }
    const char *rom_path = argc == 2 ? argv[1] : BOOT_OK_ROM;
    std::ifstream input(rom_path, std::ios::binary);
    std::vector<uint32_t> rom;
    while (input)
    {
        unsigned char bytes[4] = {};
        input.read(reinterpret_cast<char *>(bytes), sizeof(bytes));
        if (input.gcount())
            rom.push_back(uint32_t(bytes[0]) | uint32_t(bytes[1]) << 8 |
                          uint32_t(bytes[2]) << 16 | uint32_t(bytes[3]) << 24);
    }
    if (!input.eof() || input.bad() || rom.empty())
    {
        std::fprintf(stderr, "Cannot read ROM image %s\n", rom_path);
        return 1;
    }
    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_soc soc(&context);
    soc.rx = 1;
    // Sample the middle of each serial bit. Only the TX pin supplies stdout.
    constexpr unsigned bit_clocks = 16;
    constexpr unsigned cycle_budget = 1000000;
    const bool color = isatty(STDERR_FILENO) && !std::getenv("NO_COLOR");
    const char *normal = color ? "\033[0m" : "";
    std::fprintf(stderr,
                 "%s[boot]%s reset PC 0x00000000 | UART 8N1, %u clocks/bit\n",
                 color ? "\033[36m" : "", normal, bit_clocks);
    unsigned received = 0, last_stop_cycle = 0;
    unsigned remaining = 0, bit = 0, byte = 0;
    for (unsigned cycle = 0; cycle < cycle_budget; ++cycle)
    {
        soc.reset = cycle < 2;
        soc.clk = 0;
        soc.eval();
        const auto index = soc.rom_address / 4;
        soc.rom_data = index < rom.size() ? rom[index] : 0;
        soc.clk = 1;
        soc.eval();
        if (soc.reset)
            continue;
        if (soc.halted)
        {
            std::fputs("CPU halted during boot\n", stderr);
            return 1;
        }
        if (remaining == 0)
        {
            if (!soc.tx)
            {
                remaining = bit_clocks / 2;
                bit = 0;
                byte = 0;
            }
        }
        else if (--remaining == 0)
        {
            if (bit == 0 && soc.tx)
                continue;
            if (bit == 9)
            {
                if (!soc.tx)
                {
                    std::fputs("UART framing error\n", stderr);
                    return 1;
                }
                if (std::putchar(byte) == EOF)
                    return 1;
                ++received;
                last_stop_cycle = cycle;
                continue;
            }
            if (bit != 0)
                byte |= static_cast<unsigned>(soc.tx) << (bit - 1);
            ++bit;
            remaining = bit_clocks;
        }
    }
    soc.final();
    if (remaining != 0 || std::fflush(stdout) != 0)
        return 1;
    std::fprintf(stderr, "%s[sim]%s %u clocks | %u UART bytes received",
                 color ? "\033[32m" : "", normal, cycle_budget, received);
    if (received)
        std::fprintf(stderr, " | final stop bit sampled at cycle %u",
                     last_stop_cycle);
    std::fputc('\n', stderr);
    return 0;
}
