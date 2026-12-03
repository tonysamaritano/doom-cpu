#include "Vboot_ok.h"
#include <cstdio>

int main()
{
    VerilatedContext context;
    context.threads(1);
    Vboot_ok soc(&context);
    soc.rx = 1;
    // Sample the middle of each serial bit. Only the TX pin supplies stdout.
    constexpr unsigned bit_clocks = 16;
    unsigned remaining = 0, bit = 0, byte = 0;
    for (unsigned cycle = 0; cycle < 2048; ++cycle)
    {
        soc.reset = cycle < 2;
        soc.clk = 0;
        soc.eval();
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
                continue;
            }
            if (bit != 0)
                byte |= static_cast<unsigned>(soc.tx) << (bit - 1);
            ++bit;
            remaining = bit_clocks;
        }
    }
    soc.final();
    return remaining != 0 || std::fflush(stdout) != 0;
}
