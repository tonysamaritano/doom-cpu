#include "machine.h"
#include "profiles.h"
#include "rom_image.h"
#include "spi_lcd.h"
#include "uart_stop_line.h"
#include <algorithm>
#include <charconv>
#include <chrono>
#include <cstdio>
#include <optional>
#include <stdexcept>
#include <thread>
#include <utility>

namespace
{
struct Options
{
    const rd::Profile *profile = nullptr;
    const char *rom = nullptr;
    const char *output = nullptr;
    bool observe_lcd = false, window = false;
    unsigned frame_rate = 0;
    std::optional<std::string_view> marker;
    uint64_t limit = 200000000;
};

bool parse(int argc, char **argv, Options &options)
{
    int i = 1;
    while (i < argc - 1)
    {
        const std::string_view flag = argv[i++];
#ifdef RD32I_FRAMEBUFFER_WINDOW
        if (flag == "--lcd-window")
        {
            options.window = options.observe_lcd = true;
            continue;
        }
#endif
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
        else if (flag == "--frame-rate")
        {
            const auto end = arg.data() + arg.size();
            const auto parsed =
                std::from_chars(arg.data(), end, options.frame_rate);
            if (parsed.ec != std::errc{} || parsed.ptr != end ||
                !options.frame_rate || options.frame_rate > 1000)
                return false;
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
        (options.frame_rate && !options.window) ||
        (options.observe_lcd && !options.profile->spi.size))
        return false;
    options.rom = argv[i];
    return true;
}
#ifdef RD32I_FRAMEBUFFER_WINDOW
class LcdPlayback
{
  public:
    explicit LcdPlayback(unsigned rate) : frame_rate(rate)
    {
    }

    bool is_open() const
    {
        return window.is_open();
    }

    bool update(const SpiLcd &lcd)
    {
        const auto now = Clock::now();
        if (now >= next_poll)
        {
            if (!window.poll_events())
                return false;
            next_poll = now + std::chrono::milliseconds(8);
        }
        if (displayed == lcd.frame_count())
            return true;
        if (!displayed)
            first_frame = now;
        if (frame_rate)
        {
            // Anchor deadlines to the first frame so render time and sleep
            // overshoot do not accumulate over the course of a recording.
            const auto offset =
                std::chrono::duration<double>(double(displayed) / frame_rate);
            std::this_thread::sleep_until(first_frame + offset);
        }
        if (!window.show(*lcd.frame()))
            throw std::runtime_error("LCD presentation failed");
        ++displayed;
        last_frame = Clock::now();
        return true;
    }

    void report() const
    {
        if (displayed > 1)
            std::fprintf(stderr, "%llu frames presented at %.2f frames/s\n",
                         static_cast<unsigned long long>(displayed),
                         (displayed - 1) / std::chrono::duration<double>(
                                               last_frame - first_frame)
                                               .count());
    }

  private:
    using Clock = std::chrono::steady_clock;
    FramebufferWindow window{SpiLcd::size, true};
    unsigned frame_rate;
    uint64_t displayed = 0;
    Clock::time_point first_frame, last_frame, next_poll;
};
#endif
} // namespace

int main(int argc, char **argv)
{
    Options options;
    if (!parse(argc, argv, options))
    {
        std::fprintf(stderr,
                     "Usage: rd32-interpreter --profile NAME [--max-steps N] "
                     "[--stop-on-line TEXT] [--spi-lcd] [--frame-out LCD.ppm] "
#ifdef RD32I_FRAMEBUFFER_WINDOW
                     "[--lcd-window [--frame-rate HZ]] "
#endif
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
        bus.yield_requested |= stopped;
    };
#ifdef RD32I_FRAMEBUFFER_WINDOW
    std::optional<LcdPlayback> window;
    if (options.window)
    {
        window.emplace(options.frame_rate);
        if (!window->is_open())
        {
            std::fputs("Cannot open SPI LCD window\n", stderr);
            return 1;
        }
    }
#endif
    uint64_t steps = 0;
    try
    {
        while (steps < options.limit && !stopped && !cpu.halted)
        {
            const uint64_t remaining = options.limit - steps;
            steps += cpu.run(bus, options.window
                                      ? std::min<uint64_t>(remaining, 262144)
                                      : remaining);
#ifdef RD32I_FRAMEBUFFER_WINDOW
            if (window && !window->update(*lcd))
            {
                if (!options.output)
                    return 0;
                std::fputs("Window closed before LCD capture completed\n",
                           stderr);
                return 2;
            }
#endif
        }
    }
    catch (const std::exception &error)
    {
        std::fprintf(stderr, "PC 0x%08x: %s\n", cpu.pc, error.what());
        return 1;
    }
    std::fprintf(stderr, "%llu steps, PC 0x%08x\n",
                 static_cast<unsigned long long>(steps), cpu.pc);
#ifdef RD32I_FRAMEBUFFER_WINDOW
    if (window)
        window->report();
#endif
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
