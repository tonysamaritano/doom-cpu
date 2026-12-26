#include "console_regs.h"
#include "machine.h"
#include "pin_script.h"
#include "profiles.h"
#include "rom_image.h"
#include "spi_lcd.h"
#include "uart_dialog.h"
#include "uart_stop_line.h"
#include <algorithm>
#include <charconv>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <optional>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>

namespace
{
struct Options
{
    const rd::Profile *profile = nullptr;
    const char *rom = nullptr;
    const char *output = nullptr;
    const char *frames = nullptr;
    const char *snapshot = nullptr;
    uint32_t watch_begin = 0;
    uint64_t watch_end = 0;
    bool observe_lcd = false, window = false;
    unsigned frame_rate = 0;
    std::optional<std::string_view> marker;
    std::string_view prompt, burst;
    const char *dialog = nullptr;
    const char *pins = nullptr;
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
        else if (flag == "--stop-on-line" && UartStopLine::valid(arg))
            options.marker = arg;
        else if (flag == "--pins" && !options.pins && !arg.empty())
            options.pins = arg.data();
        else if (flag == "--dialog" && !options.dialog &&
                 options.prompt.empty() && !arg.empty())
            options.dialog = arg.data();
        else if (flag == "--exchange" && !options.dialog &&
                 options.prompt.empty() && !arg.empty() &&
                 arg.find_first_of("\r\n") == arg.npos && i < argc - 1 &&
                 *argv[i])
        {
            options.prompt = arg;
            options.burst = argv[i++];
        }
        else if (flag == "--frame-out")
        {
            options.output = arg.data();
            options.observe_lcd = true;
        }
        else if (flag == "--frames-out" && !arg.empty())
        {
            options.frames = arg.data();
            options.observe_lcd = true;
        }
        else if (flag == "--snapshot" && !arg.empty())
            options.snapshot = arg.data();
        else if (flag == "--watch")
        {
            const auto end = arg.data() + arg.size();
            const auto colon = std::find(arg.data(), end, ':');
            if (colon == end)
                return false;
            const auto address =
                std::from_chars(arg.data(), colon, options.watch_begin, 16);
            uint64_t bytes = 0;
            const auto count = std::from_chars(colon + 1, end, bytes);
            constexpr uint64_t address_space = uint64_t{1} << 32;
            if (address.ec != std::errc{} || address.ptr != colon ||
                count.ec != std::errc{} || count.ptr != end || !bytes ||
                bytes > address_space - options.watch_begin)
                return false;
            options.watch_end = options.watch_begin + bytes;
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
        (options.pins && (!options.profile->inputs.size || !options.marker)) ||
        ((options.dialog || !options.prompt.empty()) &&
         (!options.profile->uart_rx_depth || !options.marker)) ||
        (options.frame_rate && !options.window) ||
        (options.observe_lcd && !options.profile->spi.size))
        return false;
    options.rom = argv[i];
    return true;
}

bool write_snapshot(const char *path, const rd::Cpu &cpu, const rd::Bus &bus)
{
    std::ofstream output(path, std::ios::binary);
    const auto write_word = [&](uint32_t value)
    {
        for (unsigned shift = 0; shift < 32; shift += 8)
            output.put(static_cast<char>(value >> shift));
    };
    // PC, x0-x31, SRAM base and size, then the SRAM bytes. Words are
    // little-endian.
    output.write("RDSNAP1", 8);
    write_word(cpu.pc);
    for (const uint32_t reg : cpu.regs)
        write_word(reg);
    const auto &ram = bus.memory();
    write_word(bus.profile.ram.base);
    write_word(uint32_t(ram.size()));
    output.write(reinterpret_cast<const char *>(ram.data()), ram.size());
    output.close();
    if (output)
        return true;
    std::fprintf(stderr, "Cannot write snapshot %s\n", path);
    return false;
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
                     "[--pins FILE] [--exchange PROMPT BYTES | --dialog FILE] "
                     "[--stop-on-line TEXT] [--spi-lcd] [--frame-out LCD.ppm] "
                     "[--frames-out DIR] [--watch HEXADDR:BYTES] "
                     "[--snapshot STATE.bin] "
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
    bool stopped = false, waiting = !options.prompt.empty();
    UartStopLine stop_line(options.marker);
    std::optional<PinScript> pins;
    UartDialog dialog;
    if (options.dialog && !dialog.open(options.dialog))
    {
        std::fputs("Invalid UART dialog\n", stderr);
        return 1;
    }
    bus.uart_output = [&](uint8_t ch)
    {
        if (pins)
            pins->consume(bus.device_time(), ch);
        if (waiting)
        {
            if (!options.prompt.empty() &&
                ch == uint8_t(options.prompt.front()))
                options.prompt.remove_prefix(1);
            else if (options.prompt.empty() && ch == '\n')
            {
                bus.schedule_uart(options.burst);
                waiting = false;
            }
            else
                throw std::runtime_error("Unexpected UART prompt");
            return;
        }
        if (!options.dialog && bus.receiving_uart())
            throw std::runtime_error("Guest replied during UART burst");
        if (std::putchar(ch) == EOF)
            throw std::runtime_error("UART output failed");
        if (auto reply = dialog.consume(ch); !reply.bytes.empty())
        {
            if (bus.receiving_uart())
                throw std::runtime_error("Overlapping UART burst");
            bus.schedule_uart(reply.bytes, 0, reply.bad_stop);
        }
        stopped |= stop_line.consume(ch);
        if (stopped && (!dialog.done() || bus.receiving_uart()))
            throw std::runtime_error("Incomplete UART dialog");
        if (stopped && pins && !pins->done())
            throw std::runtime_error("Incomplete pin script");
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
    bus.watch_begin = options.watch_begin;
    bus.watch_end = options.watch_end;
    uint64_t steps = 0, saved = 0, reported = 0;
    try
    {
        if (options.pins)
        {
            std::ifstream input(options.pins);
            pins.emplace(input, INPUTS_BITS, std::cerr);
            pins->reset(0);
            bus.input_pins = [&](uint64_t edge)
            {
                return pins->levels(edge);
            };
            bus.input_read = [&](uint64_t clock, uint32_t value)
            {
                pins->advance(clock);
                pins->record_read(clock, clock, value);
            };
        }
        if (auto reply = dialog.initial(); !reply.bytes.empty())
            bus.schedule_uart(reply.bytes, 0, reply.bad_stop);
        while (steps < options.limit && !stopped && !cpu.halted)
        {
            const uint64_t remaining = options.limit - steps;
            steps += cpu.run(bus, options.window
                                      ? std::min<uint64_t>(remaining, 262144)
                                      : remaining);
            if (const auto hit = bus.watch_hit)
            {
                // The store has executed; stores never change the PC.
                std::fprintf(stderr,
                             "WATCH frame=%llu step=%llu pc=0x%08x "
                             "address=0x%08x width=%u value=0x%08x\n",
                             static_cast<unsigned long long>(
                                 lcd ? lcd->frame_count() : 0),
                             static_cast<unsigned long long>(steps), cpu.pc - 4,
                             hit->address, hit->width, hit->value);
                for (unsigned r = 1; r < 32; ++r)
                    std::fprintf(stderr, "%sr%u=0x%08x",
                                 r == 1 ? "WATCH regs " : " ", r, cpu.regs[r]);
                std::fputc('\n', stderr);
                bus.watch_hit.reset();
            }
            // Releasing chip select yields, so this is the exact step that
            // completed the frame.
            if (lcd && options.watch_end && lcd->frame_count() != reported)
            {
                reported = lcd->frame_count();
                std::fprintf(stderr, "FRAME %llu step=%llu\n",
                             static_cast<unsigned long long>(reported),
                             static_cast<unsigned long long>(steps));
            }
            if (options.frames && saved < lcd->frame_count())
            {
                char name[32];
                std::snprintf(name, sizeof(name), "/frame-%05llu.ppm",
                              static_cast<unsigned long long>(saved++));
                const auto path = std::string(options.frames) + name;
                if (!write_ppm(path.c_str(), SpiLcd::size, *lcd->frame()))
                    return 1;
            }
#ifdef RD32I_FRAMEBUFFER_WINDOW
            if (window && !window->update(*lcd))
            {
                if (options.output || (options.marker && !stopped))
                {
                    std::fputs("Capture interrupted by window close\n", stderr);
                    return 2;
                }
                return options.snapshot &&
                               !write_snapshot(options.snapshot, cpu, bus)
                           ? 1
                           : 0;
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
    if (options.snapshot && !write_snapshot(options.snapshot, cpu, bus))
        return 1;
    return std::fflush(stdout) == 0 ? 0 : 1;
}
