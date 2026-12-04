#include "Vrisc_doom_soc.h"
#include "display.h"
#include "framebuffer.h"
#include "rom_image.h"
#include "spi_lcd.h"
#include <charconv>
#include <cinttypes>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <optional>
#include <string_view>
#include <unistd.h>
#include <vector>

struct Options
{
    const char *rom_path = nullptr;
    uint64_t cycles = 1000000;
    std::optional<std::string_view> expected;
    std::optional<std::string_view> stop_line;
    std::optional<uint32_t> begin_pc, end_pc;
    std::optional<SramFramebuffer> framebuffer;
    const char *framebuffer_path = nullptr;
    bool spi_lcd = false;
    bool framebuffer_window = false;
};

template <typename T>
static bool parse_unsigned(std::string_view value, T &number, int base = 10)
{
    const char *end = value.data() + value.size();
    const auto parsed = std::from_chars(value.data(), end, number, base);
    return parsed.ec == std::errc{} && parsed.ptr == end;
}

static bool parse_options(int argc, char **argv, Options &options)
{
    int next = 1;
    while (next < argc && argv[next][0] == '-')
    {
        const std::string_view flag = argv[next++];
        if (flag == "--")
            break;
        if (flag == "--spi-lcd")
        {
            if (options.framebuffer || options.spi_lcd)
                return false;
            options.spi_lcd = true;
            continue;
        }
        if (flag == "--framebuffer-window")
        {
            options.framebuffer_window = true;
            continue;
        }
        if (next == argc)
            return false;
        const std::string_view argument = argv[next++];
        if (flag == "--cycles")
        {
            if (!parse_unsigned(argument, options.cycles) ||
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
                return parse_unsigned(value, pc, 16) && pc % 4 == 0;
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
        else if (flag == "--stop-on-line")
        {
            if (argument.empty() ||
                argument.find_first_of("\r\n") != std::string_view::npos)
                return false;
            options.stop_line = argument;
        }
        else if (flag == "--framebuffer")
        {
            if (argc - next < 4 || options.framebuffer || options.spi_lcd)
                return false;
            auto address = argument;
            const bool hex = address.substr(0, 2) == "0x";
            if (hex)
                address.remove_prefix(2);
            SramFramebuffer framebuffer;
            if (!parse_unsigned(address, framebuffer.address, hex ? 16 : 10) ||
                !parse_unsigned(argv[next++], framebuffer.size.width) ||
                !parse_unsigned(argv[next++], framebuffer.size.height) ||
                !parse_unsigned(argv[next++], framebuffer.stride) ||
                std::string_view(argv[next++]) != "rgb565")
                return false;
            options.framebuffer = framebuffer;
        }
        else if (flag == "--framebuffer-out")
            options.framebuffer_path = argument.data();
        else
            return false;
    }
    if (next != argc - 1 ||
        (options.framebuffer.has_value() || options.spi_lcd) !=
            (options.framebuffer_path || options.framebuffer_window))
        return false;
    options.rom_path = argv[next];
    return true;
}

int main(int argc, char **argv)
{
    Options options;
    if (!parse_options(argc, argv, options))
    {
        std::fputs(
            "Usage: rd32i_sim [--cycles N] [--expect TEXT] [--measure "
            "BEGIN_PC END_PC] [--stop-on-line TEXT]\n"
            "                 [--spi-lcd | --framebuffer ADDRESS WIDTH HEIGHT "
            "STRIDE rgb565\n"
            "                  [--framebuffer-out IMAGE.ppm] "
            "[--framebuffer-window]] ROM\n",
            stderr);
        return 1;
    }
    if (options.framebuffer && !options.framebuffer->in_sram())
    {
        std::fputs("Framebuffer dimensions, byte stride, or address exceed "
                   "the SRAM region\n",
                   stderr);
        return 1;
    }
#ifndef RD32I_FRAMEBUFFER_WINDOW
    if (options.framebuffer_window)
    {
        std::fputs("Framebuffer window requires macOS\n", stderr);
        return 1;
    }
#endif
    const auto rom = load_rom(options.rom_path, RD32I_ROM_SIZE);
    if (rom.empty())
        return 1;
    ImageSize image_size{};
    if (options.spi_lcd)
        image_size = SpiLcd::size;
    else if (options.framebuffer)
        image_size = options.framebuffer->size;

#ifdef RD32I_FRAMEBUFFER_WINDOW
    std::unique_ptr<FramebufferWindow> window;
    if (options.framebuffer_window)
    {
        window =
            std::make_unique<FramebufferWindow>(image_size, options.spi_lcd);
        if (!window->is_open())
        {
            std::fputs("Cannot open framebuffer window\n", stderr);
            return 1;
        }
    }
#endif
    std::optional<SpiLcd> lcd;
    if (options.spi_lcd)
        lcd.emplace();
    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_soc soc(&context);
    soc.rx = 1;
    soc.spi_miso = 0;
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
    bool stopped = false;
    bool cancelled = false;
    bool line_matches = true;
    size_t line_length = 0;
    unsigned remaining = 0, bit = 0, byte = 0;
    uint64_t cycle = 0;
    for (; cycle < options.cycles; ++cycle)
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
        if (lcd)
        {
            if (const char *error = lcd->sample(soc.spi_cs_n, soc.spi_sclk,
                                                soc.spi_dc, soc.spi_mosi))
            {
                std::fprintf(stderr,
                             "Invalid SPI LCD transaction at cycle %" PRIu64
                             ": %s\n",
                             cycle, error);
                return 1;
            }
        }
        if (soc.halted)
        {
            std::fputs("CPU halted during simulation\n", stderr);
            return 1;
        }
#ifdef RD32I_FRAMEBUFFER_WINDOW
        if (window && cycle % 4096 == 0)
        {
            if (window->wants_frame())
            {
                if (lcd)
                {
                    if (const auto *frame = lcd->frame();
                        frame && !window->show(*frame))
                        return 1;
                }
                else if (!window->show(options.framebuffer->snapshot(soc)))
                    return 1;
            }
            else if (!window->is_open())
            {
                // A window-only run can end before its UART stop line.
                if (!options.framebuffer_path && !options.expected &&
                    !options.begin_pc)
                {
                    cancelled = true;
                    break;
                }
                window.reset();
            }
        }
#endif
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
                if (options.stop_line)
                {
                    const auto marker = *options.stop_line;
                    if (byte == '\n')
                    {
                        if (line_matches && line_length == marker.size())
                        {
                            stopped = true;
                            break;
                        }
                        line_matches = true;
                        line_length = 0;
                    }
                    else if (line_matches)
                    {
                        line_matches = line_length < marker.size() &&
                                       byte == static_cast<unsigned char>(
                                                   marker[line_length]);
                        ++line_length;
                    }
                }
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
    if (cancelled)
        return 0;
    if (options.expected &&
        (received != options.expected->size() || remaining != 0))
    {
        std::fprintf(stderr,
                     "UART expectation timed out after %" PRIu64
                     " clocks (%" PRIu64 " of %zu bytes received)\n",
                     options.cycles, received, options.expected->size());
        return 2;
    }
    if (options.stop_line && !stopped)
    {
        std::fprintf(stderr,
                     "UART stop line not received after %" PRIu64 " clocks\n",
                     options.cycles);
        return 2;
    }
    const uint64_t clocks = cycle + (stopped ? 1 : 0);
    std::fprintf(stderr,
                 "%s[sim]%s %" PRIu64 " clocks | %" PRIu64
                 " UART bytes received",
                 color ? "\033[32m" : "", normal, clocks, received);
    if (received)
        std::fprintf(stderr, " | final stop bit sampled at cycle %" PRIu64,
                     last_stop_cycle);
    std::fputc('\n', stderr);
    if (lcd && lcd->receiving_frame())
    {
        std::fputs("SPI LCD frame incomplete at end of simulation: chip select "
                   "is still active\n",
                   stderr);
        return 1;
    }
    if (lcd && !lcd->frame())
    {
        std::fputs("SPI LCD frame incomplete: no frame received\n", stderr);
        return 1;
    }
    if (lcd || options.framebuffer)
    {
        std::vector<uint8_t> sram_pixels;
        if (options.framebuffer)
            sram_pixels = options.framebuffer->snapshot(soc);
        const auto &pixels = lcd ? *lcd->frame() : sram_pixels;
        if (options.framebuffer_path &&
            !write_ppm(options.framebuffer_path, image_size, pixels))
            return 1;
#ifdef RD32I_FRAMEBUFFER_WINDOW
        if (window)
        {
            if (!window->show(pixels))
                return 1;
            window->wait_until_closed();
        }
#endif
    }
    return 0;
}
