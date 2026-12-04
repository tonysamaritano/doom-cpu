#include "machine.h"
#include "profiles.h"
#include "rom_image.h"
#include "uart_stop_line.h"
#include <charconv>
#include <cstdio>
#include <optional>
#include <stdexcept>
#include <utility>

namespace
{
struct Options
{
    const rd::Profile *profile = nullptr;
    const char *rom = nullptr;
    const char *output = nullptr;
    bool observe_lcd = false;
    std::optional<std::string_view> marker;
    uint64_t limit = 200000000;
};

bool parse(int argc, char **argv, Options &options)
{
    int i = 1;
    while (i < argc - 1)
    {
        const std::string_view flag = argv[i++];
        if (flag == "--spi-lcd")
        {
            options.observe_lcd = true;
            continue;
        }
        if (i >= argc - 1)
            return false;
        const std::string_view arg = argv[i++];
        if (flag == "--profile")
            options.profile = rd::find_profile(arg);
        else if (flag == "--stop-on-line" && !arg.empty())
            options.marker = arg;
        else if (flag == "--frame-out")
        {
            options.output = arg.data();
            options.observe_lcd = true;
        }
        else if (flag == "--max-steps")
        {
            const auto end = arg.data() + arg.size();
            const auto parsed = std::from_chars(arg.data(), end, options.limit);
            if (parsed.ec != std::errc{} || parsed.ptr != end || !options.limit)
                return false;
        }
        else
            return false;
    }
    if (!options.profile || i != argc - 1 ||
        (options.observe_lcd && !options.profile->spi.size))
        return false;
    options.rom = argv[i];
    return true;
}
} // namespace

int main(int argc, char **argv)
{
    Options options;
    if (!parse(argc, argv, options))
    {
        std::fprintf(stderr,
                     "Usage: rd32-interpreter --profile NAME [--max-steps N] "
                     "[--stop-on-line TEXT] [--spi-lcd] [--frame-out LCD.ppm] "
                     "ROM\nProfiles:");
        for (const auto &entry : rd::profiles)
            std::fprintf(stderr, " %.*s", int(entry.name.size()),
                         entry.name.data());
        std::fputc('\n', stderr);
        return 1;
    }
    auto image = load_rom(options.rom, options.profile->rom.size);
    if (image.empty())
        return 1;
    std::optional<SpiLcd> lcd;
    if (options.observe_lcd)
        lcd.emplace();
    rd::Bus bus(*options.profile, std::move(image), lcd ? &*lcd : nullptr);
    rd::Cpu cpu(options.profile->rom.base);
    bool stopped = false;
    UartStopLine stop_line(options.marker);
    bus.uart_output = [&](uint8_t ch)
    {
        if (std::putchar(ch) == EOF)
            throw std::runtime_error("UART output failed");
        stopped |= stop_line.consume(ch);
    };
    uint64_t steps = 0;
    try
    {
        while (steps < options.limit && !stopped && !cpu.halted)
        {
            cpu.step(bus);
            ++steps;
        }
    }
    catch (const std::exception &error)
    {
        std::fprintf(stderr, "PC 0x%08x: %s\n", cpu.pc, error.what());
        return 1;
    }
    std::fprintf(stderr, "%llu steps, PC 0x%08x\n",
                 static_cast<unsigned long long>(steps), cpu.pc);
    if (cpu.halted)
    {
        std::fprintf(stderr,
                     "Nested fault; trap PC=0x%08x cause=%u value=0x%08x\n",
                     cpu.csr[rd::Cpu::TrapPc], cpu.csr[rd::Cpu::TrapCause],
                     cpu.csr[rd::Cpu::TrapValue]);
        return 1;
    }
    if (lcd)
        std::fprintf(stderr, "%llu complete SPI LCD frames\n",
                     static_cast<unsigned long long>(lcd->frame_count()));
    if (options.marker && !stopped)
    {
        std::fputs("UART marker timed out\n", stderr);
        return 2;
    }
    if (options.output)
    {
        if (lcd->receiving_frame() || !lcd->frame())
        {
            std::fputs("Incomplete SPI LCD frame\n", stderr);
            return 2;
        }
        if (!write_ppm(options.output, SpiLcd::size, *lcd->frame()))
            return 1;
    }
    return std::fflush(stdout) == 0 ? 0 : 1;
}
