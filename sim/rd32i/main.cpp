#include "Vrisc_doom_soc.h"
#include <charconv>
#include <cinttypes>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <optional>
#include <string_view>
#include <unistd.h>
#include <vector>

struct Options
{
    const char *rom_path = nullptr;
    uint64_t cycles = 1000000;
    std::optional<std::string_view> expected;
    std::optional<uint32_t> begin_pc, end_pc;
};

static bool parse_options(int argc, char **argv, Options &options)
{
    int next = 1;
    while (next < argc && argv[next][0] == '-')
    {
        const std::string_view flag = argv[next++];
        if (flag == "--")
            break;
        if (next == argc)
            return false;
        const std::string_view argument = argv[next++];
        if (flag == "--cycles")
        {
            const char *end = argument.data() + argument.size();
            const auto parsed =
                std::from_chars(argument.data(), end, options.cycles);
            if (parsed.ec != std::errc{} || parsed.ptr != end ||
                options.cycles == 0)
                return false;
        }
        else if (flag == "--measure")
        {
            if (next == argc || options.begin_pc)
                return false;
            auto parse_pc = [](std::string_view value, uint32_t &pc)
            {
                if (value.substr(0, 2) == "0x")
                    value.remove_prefix(2);
                auto end = value.data() + value.size();
                auto result = std::from_chars(value.data(), end, pc, 16);
                return result.ec == std::errc{} && result.ptr == end &&
                       pc % 4 == 0;
            };
            uint32_t first, last;
            if (!parse_pc(argument, first) || !parse_pc(argv[next++], last) ||
                first == last)
                return false;
            options.begin_pc = first;
            options.end_pc = last;
        }
        else if (flag == "--expect")
            options.expected = argument;
        else
            return false;
    }
    if (next != argc - 1)
        return false;
    options.rom_path = argv[next];
    return true;
}

static std::vector<uint32_t> load_rom(const char *path)
{
    std::ifstream input(path, std::ios::binary | std::ios::ate);
    const std::streamoff size = input.tellg();
    if (size < 0)
    {
        std::fprintf(stderr, "Cannot read ROM image %s\n", path);
        return {};
    }
    if (size == 0)
    {
        std::fprintf(stderr, "ROM image is empty: %s\n", path);
        return {};
    }
    if (size > RD32I_ROM_SIZE)
    {
        std::fprintf(stderr,
                     "ROM image exceeds the %ju-byte profile limit: %s\n",
                     static_cast<uintmax_t>(RD32I_ROM_SIZE), path);
        return {};
    }

    input.seekg(0);
    std::vector<uint32_t> rom;
    rom.reserve((static_cast<size_t>(size) + 3) / 4);
    for (std::streamoff remaining = size; remaining > 0; remaining -= 4)
    {
        unsigned char bytes[4] = {};
        input.read(reinterpret_cast<char *>(bytes),
                   remaining < 4 ? remaining : 4);
        rom.push_back(uint32_t(bytes[0]) | uint32_t(bytes[1]) << 8 |
                      uint32_t(bytes[2]) << 16 | uint32_t(bytes[3]) << 24);
    }
    if (!input || input.peek() != EOF || input.bad())
    {
        std::fprintf(stderr, "Cannot read ROM image %s\n", path);
        return {};
    }
    return rom;
}

int main(int argc, char **argv)
{
    Options options;
    if (!parse_options(argc, argv, options))
    {
        std::fputs("Usage: rd32i_sim [--cycles N] [--expect TEXT] [--measure "
                   "BEGIN_PC END_PC] ROM\n",
                   stderr);
        return 1;
    }
    const auto rom = load_rom(options.rom_path);
    if (rom.empty())
        return 1;

    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_soc soc(&context);
    soc.rx = 1;
    // Sample the middle of each serial bit. Only the TX pin supplies stdout.
    constexpr unsigned bit_clocks = RD32I_UART_CLKS_PER_BIT;
    const bool color = isatty(STDERR_FILENO) && !std::getenv("NO_COLOR");
    const char *normal = color ? "\033[0m" : "";
    std::fprintf(
        stderr,
        "%s[boot]%s reset PC 0x%08" PRIx32 " | UART 8N1, %u clocks/bit\n",
        color ? "\033[36m" : "", normal, uint32_t{RD32I_ROM_BASE}, bit_clocks);

    uint64_t received = 0, last_stop_cycle = 0;
    std::optional<uint64_t> begin_cycle;
    uint64_t instructions = 0;
    bool measured = false;
    unsigned remaining = 0, bit = 0, byte = 0;
    for (uint64_t cycle = 0; cycle < options.cycles; ++cycle)
    {
        soc.reset = cycle < 2;
        soc.clk = 0;
        soc.eval();
        const auto index = soc.rom_address / 4;
        soc.rom_data = index < rom.size() ? rom[index] : 0;
        if (options.begin_pc && !measured && !soc.reset && soc.retire_valid)
        {
            if (!begin_cycle && soc.retire_pc == *options.begin_pc)
                begin_cycle = cycle;
            if (begin_cycle)
            {
                if (soc.retire_pc == *options.end_pc)
                {
                    std::fprintf(stderr,
                                 "[measure] %" PRIu64 " cycles, %" PRIu64
                                 " retired instructions\n",
                                 cycle - *begin_cycle, instructions);
                    measured = true;
                }
                else
                    ++instructions;
            }
        }
        soc.clk = 1;
        soc.eval();
        if (soc.reset)
            continue;
        if (soc.halted)
        {
            std::fputs("CPU halted during simulation\n", stderr);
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
                {
                    std::perror("Cannot write UART output");
                    return 1;
                }
                if (options.expected)
                {
                    const auto expected = *options.expected;
                    if (received >= expected.size() ||
                        byte != static_cast<unsigned char>(expected[received]))
                    {
                        std::fprintf(
                            stderr,
                            "Unexpected UART byte 0x%02x at offset %" PRIu64
                            "\n",
                            byte, received);
                        return 1;
                    }
                }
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
    if (options.begin_pc && !measured)
    {
        std::fputs("Measurement interval did not complete\n", stderr);
        return 2;
    }
    if (std::fflush(stdout) != 0)
    {
        std::perror("Cannot write UART output");
        return 1;
    }
    if (options.expected &&
        (received != options.expected->size() || remaining != 0))
    {
        std::fprintf(stderr,
                     "UART expectation timed out after %" PRIu64
                     " clocks (%" PRIu64 " of %zu bytes received)\n",
                     options.cycles, received, options.expected->size());
        return 2;
    }
    std::fprintf(stderr,
                 "%s[sim]%s %" PRIu64 " clocks | %" PRIu64
                 " UART bytes received",
                 color ? "\033[32m" : "", normal, options.cycles, received);
    if (received)
        std::fprintf(stderr, " | final stop bit sampled at cycle %" PRIu64,
                     last_stop_cycle);
    std::fputc('\n', stderr);
    return 0;
}
