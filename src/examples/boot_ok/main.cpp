#include "Vboot_ok.h"
#include <cstdio>
#include <cstdlib>
#include <unistd.h>

int main()
{
    VerilatedContext context;
    context.threads(1);
    Vboot_ok soc(&context);
    soc.rx = 1;
    // Sample the middle of each serial bit. Only the TX pin supplies stdout.
    constexpr unsigned bit_clocks = 16;
    const bool color = isatty(STDERR_FILENO) && !std::getenv("NO_COLOR");
    const char *normal = color ? "\033[0m" : "";
    std::fprintf(stderr,
                 "%s[boot]%s reset PC 0x00000000 | UART 8N1, %u clocks/bit\n",
                 color ? "\033[36m" : "", normal, bit_clocks);
    unsigned received = 0, last_stop_cycle = 0;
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
    std::fprintf(stderr, "%s[sim]%s 2048 clocks | %u UART bytes received",
                 color ? "\033[32m" : "", normal, received);
    if (received)
        std::fprintf(stderr, " | final stop bit sampled at cycle %u",
                     last_stop_cycle);
    std::fputc('\n', stderr);
    return 0;
}
