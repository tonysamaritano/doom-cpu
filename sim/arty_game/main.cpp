#include "Vcached_soc.h"
#include "Vcached_soc___024root.h"
#include "console_events.h"
#include "ddr_fill.h"
#ifdef CACHED_SD
#include "sd_card.h"
#endif
#ifdef CACHED_FLASH
#include "flash_pins.h"
#endif
#ifdef CACHED_ETHERNET
#include "mii_pins.h"
#endif
#include "pico_lcd.h"
#include "pin_script.h"
#include "rom_image.h"
#ifdef CACHED_TFT
#include "tft_pins.h"
#endif
#include "tp1_profile.h"
#include "uart_dialog.h"
#include "uart_stop_line.h"
#include <algorithm>
#include <array>
#include <charconv>
#include <cinttypes>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <numeric>
#include <optional>
#include <string_view>
#include <vector>

namespace
{
constexpr bool simulate_lcd = SIMULATE_LCD;
#ifdef CACHED_STREAM
constexpr bool sample_panel = true;
#else
constexpr bool sample_panel = simulate_lcd;
#endif
constexpr unsigned width = 320, height = 200;
using Frame = std::array<uint8_t, width * height>;
using Image = std::vector<uint32_t>;
using Soc = Vcached_soc;

// A read-only view of the four SRAM byte lanes in the Verilated model.
// The framebuffer starts at word zero. Match the native little-endian
// word digest without a bus request, a guest readback or a clock edge.
uint32_t frame_digest(const Soc &soc)
{
    const auto &ram = *soc.rootp;
    const auto &lo =
        ram.cached_soc__DOT__video__DOT__ram__DOT__byte_lane__BRA__0__KET____DOT__mem;
    const auto &b1 =
        ram.cached_soc__DOT__video__DOT__ram__DOT__byte_lane__BRA__1__KET____DOT__mem;
    const auto &b2 =
        ram.cached_soc__DOT__video__DOT__ram__DOT__byte_lane__BRA__2__KET____DOT__mem;
    const auto &hi =
        ram.cached_soc__DOT__video__DOT__ram__DOT__byte_lane__BRA__3__KET____DOT__mem;
    uint32_t hash = 2166136261u;
    for (unsigned i = 0; i < width * height / 4; ++i)
    {
        uint32_t word = lo[i] | (uint32_t(b1[i]) << 8) |
                        (uint32_t(b2[i]) << 16) | (uint32_t(hi[i]) << 24);
        hash = (hash ^ word) * 16777619u;
    }
    return hash;
}

uint32_t completed_frame_digest(const Soc &soc)
{
    const auto [setup, pixel] = tp1_activity(soc);
    if (setup || pixel)
        throw std::runtime_error("TP1 busy at frame retirement");
    return frame_digest(soc);
}

// A calibrated controller port with an 11-edge latency and occasional
// backpressure. Both reads and masked writes retire in acceptance order.
class Ddr
{
    struct Reply
    {
        bool valid = false;
        std::array<uint32_t, 4> data{};
    };
    std::array<Reply, 11> pending{};
    unsigned tail = 0, phase = 0;
#ifdef CACHED_CONSOLE
    static constexpr uint32_t initial_word = cold_ddr_word;
#else
    static constexpr uint32_t initial_word = 0;
#endif
    Image memory = Image(1u << 26, initial_word);

  public:
    uint64_t reads = 0, writes = 0;

    void preload(const Image &image)
    {
        std::copy(image.begin(), image.end(), memory.begin());
    }

    bool matches(const Image &image) const
    {
        return std::equal(image.begin(), image.end(), memory.begin());
    }

    bool map_endpoints(uint32_t first) const
    {
        return memory.front() == first && memory.back() == 0x2ffffffc;
    }

    // Sample the registered request and present due replies before mem_clk.
    void prepare(Soc &soc)
    {
        if (soc.mem_reset)
            pending = {};
        auto &reply = pending[tail];
        tail = (tail + 1) % pending.size();
        soc.rsp_valid = reply.valid;
        if (reply.valid)
            for (unsigned i = 0; i < 4; ++i)
                soc.rsp_data[i] = reply.data[i];
        soc.req_ready = !soc.mem_reset && (++phase & 31) != 0;
        reply.valid = soc.req_valid && soc.req_ready;
        if (!reply.valid)
            return;

        // The bus address counts 16-byte bursts in a 256 MiB aperture.
        auto *words = memory.data() + 4 * soc.req_addr;
        if (!soc.req_write)
        {
            std::copy_n(words, 4, reply.data.begin());
            ++reads;
        }
        else
        {
            ++writes;
            for (unsigned lane = 0; lane < 16; ++lane)
                if ((soc.req_mask >> lane) & 1)
                {
                    const uint32_t mask = 0xffu << ((lane % 4) * 8);
                    auto &word = words[lane / 4];
                    word = (word & ~mask) | (soc.req_data[lane / 4] & mask);
                }
        }
    }
};

enum Clock
{
    cpu = 1,
    graphics = 2,
    memory = 4,
};

// Use the smallest integer time base for all three clocks. One repeat has
// 39 CPU, 15 graphics and 50 memory edges. Preserve coincident rising edges.
// Only rising edges clock logic here. A falling edge may share an eval
// with the next domain unless the same clock must rise twice in a row.
std::vector<unsigned> clock_schedule()
{
    constexpr unsigned ticks = std::lcm(std::lcm(CPU_MHZ, GFX_MHZ), 1000);
    constexpr unsigned c = ticks / CPU_MHZ, g = ticks / GFX_MHZ;
    constexpr unsigned m = (ticks / 1000) * MEMORY_PERIOD_NS;
    constexpr unsigned repeat = std::lcm(std::lcm(c, g), m);
    std::vector<unsigned> result;
    for (unsigned t = 0; t < repeat; ++t)
    {
        unsigned edges = (t % c == 0 ? cpu : 0) | (t % g == 0 ? graphics : 0) |
                         (t % m == 0 ? memory : 0);
        if (!edges)
            continue;
        if (!result.empty() && (edges & result.back()))
            result.push_back(0);
        result.push_back(edges);
    }
    result.push_back(0);
    return result;
}

class Board
{
    Soc &soc;
#ifdef CACHED_SD
    SdCard card;
#endif
#ifdef CACHED_FLASH
    FlashPins flash;
#endif
#ifdef CACHED_ETHERNET
    MiiPins mii;
#endif
    PicoLcd panel;
#ifdef CACHED_TFT
    TftPins tft;
#endif
    struct Marker
    {
        uint64_t clocks, instructions;
        uint32_t digest;
    };
    std::vector<Marker> markers;
    std::vector<uint64_t> spi_clocks;
    std::ofstream *timeline = nullptr;
    size_t written = 0;
    const std::vector<unsigned> edges = clock_schedule();
    Tp1Profile *observer = nullptr;
    std::optional<uint32_t> profile_pc;
    ConsoleEvents *events = nullptr;
    uint32_t frame_limit = 0;
    struct EndOfFrames
    {
    };
    PinScript *pins;
    size_t index = 0;
    uint64_t cycles = 0, retired = 0, draws = 0;
    const uint64_t cycle_limit;
    uint32_t last_pc = 0;
    bool allow_halt = false;
    // Sample the wire at the requested rate, independently of the DUT divider.
    static constexpr unsigned bit =
        static_cast<unsigned>(CPU_MHZ * 1e6 / UART0_BAUD + 0.5);

    // UART and the LCD finish independently. Commit each row once both
    // observations exist, so an interrupted replay retains the complete prefix.
    void save_markers(bool failed = false)
    {
        while (timeline && written < markers.size())
        {
            if (simulate_lcd && written >= spi_clocks.size() && !failed)
                return;
            const auto &m = markers[written];
            auto &out = *timeline;
            char hash[9];
            std::snprintf(hash, sizeof(hash), "%08x", m.digest);
            out << written + 1 << ',' << CPU_MHZ * 1'000'000 << ',' << hash
                << ',' << m.clocks << ',' << m.instructions << ',';
            if (written < spi_clocks.size())
                out << spi_clocks[written];
            out << std::endl;
            if (!out)
                fail("Cannot save DEMO1 frame times");
            ++written;
        }
    }

    void progress() const
    {
        std::fprintf(stderr,
                     "CPU clocks %" PRIu64
                     ", last PC 0x%08x, DDR reads %" PRIu64 ", writes %" PRIu64
                     ", TP1 writes %" PRIu64 "\n",
                     cycles, last_pc, ddr.reads, ddr.writes, draws);
    }

    [[noreturn]] void fail(const char *reason) const
    {
        std::fprintf(stderr, "%s\n", reason);
        progress();
        std::exit(1);
    }

    void tick()
    {
        if (cycles == cycle_limit)
            fail("Console cycle limit reached");
        unsigned rising;
        do
        {
            rising = edges[index++];
            if (index == edges.size())
                index = 0;
            if (rising & memory)
                ddr.prepare(soc);
            if (rising & graphics)
            {
                draws += soc.sim_draw;
                if (observer)
                    observer->sample(soc);
            }
            if ((rising & cpu) && observer)
                observer->sample_cpu(soc, cycles);
            if constexpr (ConsoleEvents::available)
                if ((rising & cpu) && events)
                    events->sample(soc, retired, ddr.reads, ddr.writes, draws,
                                   completed_frame_digest);
            if ((rising & cpu) && soc.retire_valid)
            {
                // Sample the same pre-edge counters as the console trace.
                if (profile_pc && soc.retire_pc == *profile_pc)
                    observer->mark(cycles, retired);
                ++retired;
                last_pc = soc.retire_pc;
            }
#ifdef CACHED_CONSOLE
            const bool drive = pins && (rising & cpu);
            uint64_t count = 0;
            if (drive)
            {
                count =
                    soc.rootp
                        ->cached_soc__DOT__with_console__DOT__interrupts__DOT__count;
                soc.buttons = pins->advance(cycles + 1);
            }
#endif
            soc.clk = (rising & cpu) != 0;
            soc.gfx_clk = (rising & graphics) != 0;
            soc.mem_clk = (rising & memory) != 0;
#ifdef CACHED_ETHERNET
            mii.drive(soc, rising & graphics);
#endif
            soc.eval();
#ifdef CACHED_SD
            if (rising & cpu)
                soc.sd_miso = card.sample(soc.reset, soc.sd_cs_n, soc.sd_clk,
                                          soc.sd_mosi, soc.flash_cs_n);
#endif
#ifdef CACHED_FLASH
            if (rising & cpu)
                soc.flash_miso = flash.sample(soc.reset, soc.flash_cs_n,
                                              soc.flash_clk, soc.flash_mosi);
#endif
#ifdef CACHED_CONSOLE
            // The registered reply immediately after this edge belongs to
            // the request accepted on it. COUNT was sampled before the edge.
            if (drive &&
                soc.rootp
                    ->cached_soc__DOT__with_inputs__DOT__controls__DOT__rsp_valid &&
                !soc.rootp
                     ->cached_soc__DOT__with_inputs__DOT__controls__DOT__fault)
                pins->record_read(
                    cycles, count,
                    soc.rootp
                        ->cached_soc__DOT__with_inputs__DOT__controls__DOT__rsp_data);
#endif
            if (sample_panel && (rising & cpu))
            {
#ifdef CACHED_TFT
                if (auto digest =
                        tft.sample(soc.lcd_reset_n, soc.lcd_cs_n, soc.tft_wr_n,
                                   soc.lcd_dc, soc.tft_data);
                    digest && events)
                    events->tft(*digest);
#else
                if (const char *error =
                        panel.sample(soc.lcd_cs_n, soc.lcd_clk, soc.lcd_dc,
                                     soc.lcd_din, soc.lcd_reset_n, soc.lcd_bl))
                    fail(error);
                if (events)
                    events->panel(panel);
                // The decoder's frame count restarts on reset. Only a
                // completed CS transaction contributes a timestamp.
                if (timeline && panel.event() == PicoLcd::Event::Complete)
                {
                    spi_clocks.push_back(cycles + 1);
                    save_markers();
                }
#endif
            }
        } while (!(rising & cpu));
        if (soc.halted && !soc.reset && !allow_halt)
            fail("CPU halted");
        if (++cycles % 20'000'000 == 0)
            progress();
        // A marker can retire during a UART byte, even the final loader
        // acknowledgement. Stop on that exact edge, not at the next byte.
        if (frame_limit && events->frames() == frame_limit)
            throw EndOfFrames{};
    }

    void run(unsigned count)
    {
        while (count--)
            tick();
    }

    // Drive RX independently while sampling TX. Each character spans the
    // midpoint of the previous stop bit to the midpoint of its own stop bit.
    UartBurst outgoing;
    unsigned elapsed = 0;

    void advance_uart(unsigned count)
    {
        while (count && !outgoing.bytes.empty())
        {
            // A bad stop stays low for the entire bit, then returns to idle.
            const unsigned duration =
                10 * bit + (outgoing.bad_stop ? bit - bit / 2 : 0);
            const unsigned frame = 1 | (uint8_t(outgoing.bytes.front()) << 2) |
                                   (outgoing.bad_stop ? 0 : 1 << 10);
            const unsigned slot = (elapsed + bit / 2) / bit;
            soc.rx = (frame >> slot) & 1;
            const auto boundary =
                std::min((slot + 1) * bit - bit / 2, duration);
            const auto n = std::min(count, boundary - elapsed);
            run(n);
            count -= n;
            elapsed += n;
            if (elapsed == duration)
            {
                elapsed = 0;
                outgoing.bytes.remove_prefix(1);
                soc.rx = 1;
            }
        }
        run(count);
    }

    void send(uint8_t value)
    {
        const char byte = static_cast<char>(value);
        outgoing = {{&byte, 1}};
        advance_uart(10 * bit);
        outgoing = {};
    }

    void send_word(uint32_t word)
    {
        for (unsigned shift = 0; shift < 32; shift += 8)
            send(word >> shift);
    }

    void next_uart_bit()
    {
        // From the middle of one bit to the next, TX may change only on
        // the boundary. Mid-bit sampling alone misses a one-clock error.
        const auto before = soc.tx;
        advance_uart(bit - bit / 2 - 1);
        if (soc.tx != before)
            fail("Early UART edge");
        advance_uart(1);
        const auto after = soc.tx;
        advance_uart(bit / 2);
        if (soc.tx != after)
            fail("Late UART edge");
    }

    static constexpr uint64_t byte_timeout = 2'000'000;

    uint8_t receive(uint64_t timeout = byte_timeout)
    {
        while (soc.tx && timeout)
        {
            advance_uart(1);
            --timeout;
        }
        if (soc.tx)
            fail("UART timeout");
        advance_uart(bit / 2);
        if (soc.tx)
            fail("Short UART start bit");
        unsigned value = 0;
        for (unsigned i = 0; i < 8; ++i)
        {
            next_uart_bit();
            value |= soc.tx << i;
        }
        next_uart_bit();
        if (!soc.tx)
            fail("Missing UART stop bit");
        return value;
    }

    uint32_t receive_word()
    {
        uint32_t word = 0;
        for (unsigned shift = 0; shift < 32; shift += 8)
            word |= uint32_t(receive()) << shift;
        return word;
    }

    void expect(std::string_view text, uint64_t timeout = byte_timeout,
                PinScript *guest = nullptr)
    {
        for (unsigned char expected : text)
        {
            auto actual = receive(timeout);
            if (guest)
                guest->consume(cycles, actual);
            if (actual != expected)
            {
                std::fprintf(stderr, "Expected UART 0x%02x, got 0x%02x\n",
                             expected, actual);
                fail("Unexpected UART response");
            }
            timeout = byte_timeout;
        }
    }

    void upload(const Image &image, bool corrupt)
    {
        uint32_t digest = 2166136261u;
        for (uint32_t word : image)
            digest = (digest ^ word) * 16777619u;
        send('L');
        send_word(image.size() * 4);
        send_word(digest ^ uint32_t(corrupt));
        expect("<");
        for (size_t i = 0; i < image.size(); ++i)
        {
            send_word(image[i]);
            if ((i + 1) % 1024 == 0 || i + 1 == image.size())
                expect(".");
        }
        // Between the last block ACK and V the ROM scans the entire image
        // in DDR. Allow twice the observed cost per word for this scan only.
        const uint64_t start = cycles;
        expect("V", byte_timeout + 64ULL * image.size());
        std::fprintf(stderr, "DDR readback %zu words in %" PRIu64 " clocks\n",
                     image.size(), cycles - start);
        if (receive_word() != digest || !ddr.matches(image))
            fail("DDR readback mismatch");
    }

    void reset()
    {
        soc.reset = soc.gfx_reset = soc.mem_reset = 1;
        soc.rx = 1;
        soc.btn0 = 0;
        soc.req_ready = soc.rsp_valid = 0;
        soc.eval();
        run(24);
        soc.reset = soc.gfx_reset = soc.mem_reset = 0;
        if (pins)
            pins->reset(cycles);
    }

    void expect_boot()
    {
        send('?');
        expect("BOOT\n");
        send('G');
        expect("!");
    }

    void check_trap_reset()
    {
        // The image passes readback but its first instruction is illegal.
        // The CPU can halt while the UART is still shifting out the ACK.
        upload({0}, false);
        const auto reads = ddr.reads;
        allow_halt = true;
        send('G');
        expect("+");
        run(256);
        if (!soc.halted || soc.executing || ddr.reads == reads)
            fail("Expected a fatal trap before the first DDR retirement");
        allow_halt = false;
        reset();
        expect_boot();
    }

    void check_execution() const
    {
        if (!soc.executing || !ddr.reads || !ddr.writes)
            fail("Missing DDR execution or data traffic");
    }

  public:
    Ddr ddr;

    explicit Board(Soc &model, uint64_t limit, PinScript *script)
        : soc(model), pins(script), cycle_limit(limit)
    {
        soc.clk = soc.gfx_clk = soc.mem_clk = 0;
#ifdef CACHED_CONSOLE
        soc.buttons = pins ? pins->advance(0) : 0;
#endif
        reset();
    }

#ifdef CACHED_FLASH
#ifdef CACHED_SD
    void load_card(const char *path, std::string_view fault)
    {
        if (path)
            card.load(path, fault);
    }
#endif
    void load_slot(const char *path)
    {
        flash.load(path);
    }

    void finish_flash(bool wait_panel)
    {
#ifdef CACHED_SD
        card.report();
#endif
#ifdef CACHED_TFT
        const auto &mirror = tft;
#else
        const auto &mirror = panel;
#endif
        if (wait_panel)
        {
            while (!mirror.frame_count() || !soc.lcd_bl)
                tick();
            if (!soc.executing || !draws || !ddr.reads || !ddr.writes)
                fail("Expected DDR and TP1 before LCD scanout");
        }
        std::fprintf(
            stderr, "Flash words %" PRIu64 ", LCD frames %u, executing %u\n",
            flash.reads, mirror.frame_count(), unsigned(soc.executing));
        progress();
    }
#endif
#ifdef CACHED_ETHERNET
    void mii_divider(unsigned divider)
    {
        mii.set_divider(divider);
    }
    void capture_wire(const char *path)
    {
        mii.capture(path);
    }
    void finish_wire()
    {
        mii.finish();
    }
    void network(ConsoleEvents *trace)
    {
        events = trace;
        mii.exchange(
            [this]()
            {
                tick();
            },
            [this](bool incoming, uint32_t bytes)
            {
                if (events)
                    events->packet(incoming, bytes);
            });
        check_pins();
#ifdef CACHED_STREAM
        // Ethernet finishes before the last panel pixel. Keep observing
        // pins through CS release, without submitting another request.
        for (unsigned i = 0; !soc.lcd_cs_n && i < 2000000; ++i)
            tick();
        if (!soc.lcd_cs_n)
            fail("Mirror did not complete its final picture");
#endif
        events = nullptr;
    }
#endif
    void profile_at(uint32_t pc, Tp1Profile &profile)
    {
        profile_pc = pc;
        observer = &profile;
    }

  private:
    void run_console(const Image &image, std::string_view marker,
                     std::string_view prompt, std::string_view burst,
                     UartDialog &dialog, bool preload)
    {
        const bool trace_uart = events && !dialog.done();
        auto boot_guest = [&]()
        {
            // Check immediately after reset. Retaining the previous boot's
            // timestamps once grew the list by one entry per clock.
            if (!spi_clocks.empty())
                fail("Console retained DEMO1 timestamps");
            if (preload)
            {
                // Only the test ROM jumps directly to the preloaded image.
                ddr.preload(image);
                std::fputs("DDR preloaded, upload skipped\n", stderr);
            }
            else if (!image.empty())
            {
#ifdef CACHED_FLASH
                expect("RECOVERY\n", cycle_limit - cycles);
#endif
                expect_boot();
                upload(image, false);
                send('G');
                expect("+");
            }
            if (trace_uart)
                events->start_dialog();
            outgoing = dialog.initial();
        };
        boot_guest();
        // A half-duplex exchange. Host bytes arrive back to back. The
        // guest waits until the last byte before replying.
        if (!burst.empty())
        {
            // A console may initialize the panel before accepting input.
            // Only the first prompt byte gets the remaining cycle budget.
            expect(prompt, cycle_limit - cycles, pins);
            expect("\n", 2'000'000, pins);
            for (unsigned char byte : burst)
                send(byte);
        }
        UartStopLine stop(marker);
        for (;;)
        {
            const auto byte = receive(UINT64_MAX);
            if (pins)
                pins->consume(cycles, byte);
            if (events)
                events->stop_bit(byte, bit - bit / 2);
            if (std::putchar(byte) == EOF ||
                (byte == '\n' && std::fflush(stdout)))
                fail("UART output failed");
            if (!frame_limit && stop.consume(byte))
                break;
            const auto reply = dialog.consume(byte);
            if (!reply.reset && reply.bytes.empty())
                continue;
            if (!outgoing.bytes.empty())
                fail("Overlapping UART burst");
            if (reply.reset)
            {
                // Finish this stop bit before asserting all reset inputs.
                // Keep the same DDR model, clocks and total cycle budget.
                advance_uart(bit - bit / 2);
                reset();
                stop = UartStopLine(marker);
                boot_guest();
            }
            else
                outgoing = reply;
        }
    }

  public:
    void check_pins() const
    {
        if (pins && !pins->done())
            fail("Incomplete pin script");
    }

    void console(const Image &image, std::string_view marker,
                 std::string_view prompt, std::string_view burst,
                 ConsoleEvents *trace, UartDialog &dialog, bool preload,
                 uint32_t limit, bool peer)
    {
        events = trace;
        frame_limit = limit;
        try
        {
            run_console(image, marker, prompt, burst, dialog, preload);
        }
        catch (const EndOfFrames &)
        {
            // The serial and frame stops share the same completion checks.
        }
        if (!dialog.done() || !outgoing.bytes.empty())
            fail("Incomplete UART dialog");
        // Only the interactive MII exchange can own later button edges.
        if (!peer)
            check_pins();
        if (!image.empty() && !soc.executing)
            fail("Guest did not execute from DDR");
        frame_limit = 0;
        events = nullptr;
        progress();
    }

    void check_map(const Image &image)
    {
        // The LCD model resets in DDR. Its first instruction jumps into
        // boot ROM, where the two models share the same map probes.
        if (simulate_lcd)
            ddr.preload(image);
        expect(simulate_lcd ? "L" : "H", 20000);
        // Check physical delivery as well as the guest's cached readback.
        if (ddr.writes != 8 || !ddr.map_endpoints(image.front()))
            fail("Unexpected DDR writes during the address map test");
    }

    void check_data_port()
    {
        // Interrupt the first line fill before its 11-edge DDR reply.
        // A stale response after reboot would return the wrong first word.
        ddr.preload({0xdeadbeef});
        for (unsigned i = 0; !ddr.reads && i < 2048; ++i)
            tick();
        if (!ddr.reads)
            fail("Missing initial DDR read");
        const auto interrupted = ddr.reads;
        reset();
        ddr.preload({0x10203040});

        // The test ROM places adjacent scratch and warm DDR loads at
        // 0x100..0x10c. Count accepted loads parked during tag clear and
        // during the masked hit store's extra cache update cycle.
        std::array<uint64_t, 4> burst{};
        bool clear_wait = false, update_wait = false;
        for (unsigned i = 0; !burst.back() && i < 4096; ++i)
        {
            if (soc.sim_load_wait)
            {
                if (ddr.reads == interrupted)
                    clear_wait = true;
                else
                    update_wait = true;
            }
            if (soc.retire_valid && soc.retire_pc >= 0x100 &&
                soc.retire_pc <= 0x10c)
                burst[(soc.retire_pc - 0x100) / 4] = cycles;
            tick();
        }
        if (!clear_wait || !update_wait)
            fail("Missing load during D-cache clear or hit update");
        if (!burst[0] || burst[1] != burst[0] + 1)
            fail("Expected consecutive scratch load retirements");
        if (!burst[2] || burst[3] != burst[2] + 2)
            fail("Expected warm DDR loads two clocks apart");
        expect("OK\n", 20000);
        if (ddr.reads != interrupted + 4 || ddr.writes != 2)
            fail("Expected one complete refill and two stores after reset");
        std::puts("Verified data port timing, ordering, reset and traps");
    }

    void boot(const Image &image, bool handshake_only)
    {
        expect_boot();
        for (unsigned size : {0u, 3u, IMAGE_SIZE + 4u})
        {
            send('L');
            send_word(size);
            send_word(0);
            expect("!");
        }
        // The long test also covers a full packet followed by a short one.
        Image bad(handshake_only ? 1 : 1025);
        std::iota(bad.begin(), bad.end(), 0x12340000u);
        upload(bad, true);
        send('G');
        expect("!");
        check_trap_reset();
        upload(image, false);
        if (handshake_only)
        {
            std::puts(
                "Verified boot handshake, fatal trap, reset and DDR readback");
            return;
        }
        send('G');
        expect("+");
    }

    void check_bars()
    {
        expect("BARS\n", 80'000'000);
        // This ROM uses the scratch stack and writes only graphics SRAM.
        if (!soc.executing || !ddr.reads)
            fail("Missing DDR instruction fetches");
        if (panel.frame_count() != 1 || panel.clear_count() != 1 ||
            panel.half_period() != 4 || !soc.lcd_bl)
            fail("Incomplete LCD smoke test");
        // The 320x200 source has eight 40-pixel bars and a 16x16
        // corner mark. Check the scaled output directly at the pins.
        constexpr uint16_t bars[] = {0xffff, 0xffe0, 0x07ff, 0x07e0,
                                     0xf81f, 0xf800, 0x001f, 0};
        for (unsigned y = 0; y < 240; ++y)
            for (unsigned x = 0; x < 240; ++x)
            {
                uint16_t color = y < 30 || y >= 210 ? 0 : bars[x / 30];
                if (x < 12 && y >= 30 && y < 45)
                    color = x >= 3 && x < 9 && y >= 34 && y < 41 ? 0xffff : 0;
                if (panel.pixel(x, y) != color)
                    fail("LCD color bar or border mismatch");
            }
        std::puts("Verified 240x240 color bars over SPI at 8.125 MHz");
    }

    static constexpr unsigned demo_frames = 5026;

    // The fenced marker exposes all 256 active colors. SPI checks exercise
    // scanout separately.
    struct DemoFrame
    {
        uint32_t digest = 0;
#if SIMULATE_LCD
        std::array<uint8_t, 512> colors;
#endif
    };

    void check_colors(const DemoFrame &frame, unsigned number) const
    {
#if SIMULATE_LCD
        const auto &colors =
            soc.rootp
                ->cached_soc__DOT__video__DOT__with_lcd__DOT__display__DOT__frame__DOT__palette__DOT__colors;
        for (unsigned i = 0; i < 256; ++i)
        {
            unsigned wanted =
                frame.colors[2 * i] | (frame.colors[2 * i + 1] << 8);
            if (colors[i] != wanted)
            {
                std::fprintf(stderr,
                             "Frame %u palette %u expected %04x, got %04x\n",
                             number, i, wanted, unsigned(colors[i]));
                fail("LCD palette mismatch");
            }
        }
#else
        (void)frame;
        (void)number;
#endif
    }

    std::vector<DemoFrame> demo_reference(const char *reference) const
    {
        std::vector<DemoFrame> expected;
        if (reference)
        {
            expected.resize(demo_frames);
            std::ifstream hashes(std::filesystem::path(reference) /
                                     "hashes.bin",
                                 std::ios::binary);
            for (auto &frame : expected)
            {
                std::array<uint8_t, 4> bytes;
                if (!hashes.read(reinterpret_cast<char *>(bytes.data()),
                                 bytes.size()))
                    fail("Missing or truncated DEMO1 hashes.bin");
                for (unsigned i = 0; i < bytes.size(); ++i)
                    frame.digest |= uint32_t(bytes[i]) << (8 * i);
            }
            if (hashes.peek() != EOF)
                fail("Extra DEMO1 hashes");
#if SIMULATE_LCD
            std::ifstream tables(std::filesystem::path(reference) /
                                     "palettes.bin",
                                 std::ios::binary);
            for (auto &frame : expected)
                if (!tables.read(reinterpret_cast<char *>(frame.colors.data()),
                                 frame.colors.size()))
                    fail("Missing or truncated DEMO1 palettes.bin");
            if (tables.peek() != EOF)
                fail("Extra DEMO1 palettes");
#endif
        }

        return expected;
    }

    // Use a single DDR preload and keep the panel and all three clock
    // domains running across each replay. Observe F markers passively.
    void check_replay(const char *reference, bool benchmark, bool full,
                      bool wait)
    {
        const auto expected = demo_reference(reference);
        constexpr unsigned timeout = 100'000'000;
        std::array<uint16_t, 240 * 240> first{};
        unsigned total = 0;
        auto frame = [&](unsigned number, bool fast)
        {
            check_colors(expected[number - 1], number);
            unsigned digest = frame_digest(soc);
            unsigned marker = receive();
            marker |= unsigned(receive()) << 8;
            if (marker != number || digest != expected[number - 1].digest)
                fail("Replay frame number or native digest mismatch");
            ++total;
            if (number != 1)
                return;
            if (panel.frame_count() != total || panel.clear_count() != 1 ||
                panel.half_period() != (fast ? 1u : 4u) || !soc.lcd_bl)
                fail("Wrong replay speed, panel reset or incomplete frame");
            for (unsigned i = 0; i < first.size(); ++i)
            {
                auto pixel = panel.pixel(i % 240, i / 240);
                if (total == 1)
                    first[i] = pixel;
                else if (pixel != first[i])
                    fail("Replay changed first-frame LCD pixels");
            }
        };

        expect("DEMO1\n", timeout);
        if (benchmark)
        {
            // A press can arrive during verification or after readback. The
            // frame stays immutable through the final host readback and '?'.
            send(0);
            send('V');
            send(1);
            send(0);
            soc.btn0 = !wait;
            expect("F", timeout);
            frame(1, false);
            if (receive_word() != expected[0].digest)
                fail("Verification interrupted by button");
            send('.');
            expect("DONE\n");
            send('?');
            expect("DONE\n");
            send('r');
            uint32_t hash = 2166136261u;
            for (unsigned i = 0; i < width * height / 4; ++i)
                hash = (hash ^ receive_word()) * 16777619u;
            if (hash != expected[0].digest)
                fail("Replay corrupted host readback");
            send('?');
            expect("DONE\n");
            if (wait)
            {
                // After the last reply the guest enters the same wait loop
                // used after frame 5026. No PLAY marker until a fresh press.
                for (unsigned cycle = 0; cycle < CPU_MHZ * 50'000; ++cycle)
                {
                    tick();
                    if (!soc.tx)
                        fail("Automatic replay before BTN0");
                }
                soc.btn0 = 1;
            }
        }
        else
        {
            send(8);
            send('P');
            expect("PLAY\n");
            const unsigned limit = full ? demo_frames : 40;
            for (unsigned n = 1; n <= limit; ++n)
            {
                expect("F", timeout);
                frame(n, true);
            }
            if (full)
            {
                expect("DONE\n");
                run(CPU_MHZ * 20000);
                if (panel.frame_count() != total)
                    fail("Unexpected automatic replay");
            }
            soc.btn0 = 1;
        }

        // A press can arrive just after the next tic starts. Allow for
        // debounce and the in-flight frame, but require a prompt restart.
        for (unsigned pass = 0; pass < 2; ++pass)
        {
            unsigned n = pass ? 8 : 40;
            unsigned char c = receive(timeout);
            for (unsigned i = 0; c == 'F' && i < 2; ++i)
            {
                if (!pass && (benchmark || full))
                    fail("Unexpected frame after completion");
                frame(++n, true);
                c = receive(timeout);
            }
            if (c != 'P')
                fail("Expected a BTN0 restart");
            expect("LAY\n");
            for (unsigned i = 1; i <= 8; ++i)
            {
                expect("F", timeout);
                frame(i, true);
                if (i == 4)
                    soc.btn0 = 0;
            }
            soc.btn0 = 1;
        }
        check_execution();
        std::printf("Verified %u LCD frames across two BTN0 restarts\n", total);
    }

    void check_demo1(const char *reference, const char *capture,
                     std::ofstream *trace, bool prefix, std::ofstream *metrics)
    {
        // V waits for an ACK after each digest. T streams only frame markers.
        const bool verify = reference && !trace;
        const unsigned request = verify ? 3 : trace ? demo_frames : 40;
        // A shorter guest request would change the last frame's execution,
        // including the wait for the last LCD transfer. Stop the host only.
        const unsigned limit = prefix ? 256 : request;
        const auto expected = demo_reference(reference);
        timeline = trace;
        markers.reserve(limit);
        if (trace)
            *trace << "frame,cpu_hz,digest,uart_clocks,retired,spi_clocks\n";
        Tp1Profile profile;
        expect("DEMO1\n", 1'500'000'000);
        send(verify ? 'V' : 'T');
        send(request & 0xff);
        send(request >> 8);
        uint64_t previous_draws = 0;
        for (unsigned frame = 1; frame <= limit; ++frame)
        {
            expect("F", 1'500'000'000);
            // TP1 is fenced. At the first stop bit the UART's one-byte
            // queue cannot have accepted both number bytes, so the next
            // frame cannot be drawing yet. Keep timing at the third byte.
            if (reference)
                check_colors(expected[frame - 1], frame);
            const auto digest = trace ? frame_digest(soc) : 0;
            unsigned number = receive();
            number |= unsigned(receive()) << 8;
            markers.push_back({cycles, retired, digest});
            save_markers();
            if (metrics)
            {
                profile.mark(cycles, retired);
                observer = frame < limit ? &profile : nullptr;
            }
            if (number != frame)
                fail("Unexpected DEMO1 frame number");
            check_execution();
            if (simulate_lcd && (frame == 1 || frame == request))
            {
                if (panel.frame_count() != frame || panel.clear_count() != 1 ||
                    panel.half_period() != 1 || !soc.lcd_bl)
                    fail("Incomplete DEMO1 LCD transfer");
                if (frame == 1 && capture)
                {
                    std::ofstream out(capture, std::ios::binary);
                    for (unsigned y = 0; y < 240; ++y)
                        for (unsigned x = 0; x < 240; ++x)
                        {
                            auto rgb = panel.pixel(x, y);
                            out.put(rgb >> 8);
                            out.put(rgb & 255);
                        }
                    out.close();
                    if (!out)
                        fail("Cannot save LCD capture");
                }
            }
            if (draws == previous_draws)
                fail("No TP1 writes for DEMO1 frame");
            previous_draws = draws;
            if (reference)
            {
                const auto actual = verify ? receive_word() : digest;
                if (actual != expected[frame - 1].digest)
                {
                    std::fprintf(stderr, "Frame %u expected %08x, got %08x\n",
                                 frame, expected[frame - 1].digest, actual);
                    // Leave SPI empty if a bad frame was still scanning out.
                    save_markers(true);
                    fail("DEMO1 frame mismatch");
                }
                if (verify)
                    send('.');
            }
        }
        if (!prefix)
            expect("DONE\n");
        if (!prefix && !verify && !simulate_lcd)
        {
            // The guest samples inside the three-byte marker. Compare
            // modulo-2^32 intervals with independently timed stop bits.
            send('t');
            expect("CLK");
            unsigned count = receive();
            count |= unsigned(receive()) << 8;
            if (count != limit)
                fail("Wrong number of DEMO1 counter samples");
            uint32_t previous = receive_word();
            uint64_t max_error = 0;
            for (unsigned i = 1; i < count; ++i)
            {
                const uint32_t now = receive_word();
                const uint32_t interval = now - previous;
                const auto uart = markers[i].clocks - markers[i - 1].clocks;
                const auto error =
                    uart > interval ? uart - interval : interval - uart;
                if (!interval || error > 30 * bit)
                    fail("DEMO1 counter interval outside the UART marker");
                max_error = std::max(max_error, error);
                previous = now;
            }
            send('?');
            expect("DONE\n");
            std::printf("Checked %u counter intervals, largest difference "
                        "from UART %" PRIu64 " clocks\n",
                        count - 1, max_error);
        }
        progress();
        if (verify)
        {
            std::printf("Verified %u TP1 DEMO1 frame digests over UART\n",
                        limit);
            return;
        }
        if (trace)
        {
            // Interior markers overlap scanout. Observe the last sampled
            // transfer without requesting a drain from the guest.
            if (simulate_lcd && prefix)
                for (unsigned i = 0; i < 2'000'000 && spi_clocks.size() < limit;
                     ++i)
                    tick();
            if (simulate_lcd && spi_clocks.size() != limit)
                fail("Missing DEMO1 LCD transfer");
            trace->close();
            if (!*trace || written != limit)
                fail("Cannot save DEMO1 frame times");
            if (metrics)
            {
                profile.write(*metrics);
                metrics->close();
                if (!*metrics)
                    fail("Cannot save TP1 counters");
            }
            std::printf("Verified %u TP1 DEMO1 digests in timed simulation\n",
                        limit);
            return;
        }

        // Subtract matching UART stop-bit samples to exclude startup and
        // the fixed serial latency of the frame marker.
        for (unsigned last : {12u, limit})
        {
            const auto elapsed =
                markers[last - 1].clocks - markers.front().clocks;
            const auto count =
                markers[last - 1].instructions - markers.front().instructions;
            if (!count)
                fail("No retirement between frame markers");
            std::printf("TP1 DEMO1 frames 2-%u, %" PRIu64
                        " CPU clocks over %u frames, %.3f clocks/frame, "
                        "%" PRIu64 " retired, %.6f CPI\n",
                        last, elapsed, last - 1, double(elapsed) / (last - 1),
                        count, double(elapsed) / count);
        }
    }

    void check(const Frame &expected, bool smoke, bool require_tp1)
    {
        const char *marker = smoke ? "SMOK\n" : "E1M1\n";
        expect(marker, 1'500'000'000);
        check_execution();
        if (require_tp1 && !draws)
            fail("No writes by TP1");
        send('m');
        std::array<uint32_t, 8> counters;
        for (auto &value : counters)
            value = receive_word();
        if (!counters[0] || !counters[1] || !counters[2] ||
            counters[1] > counters[0])
            fail("Invalid execution counters");
        send('m');
        for (auto value : counters)
            if (receive_word() != value)
                fail("Reading counters again changed the guest snapshot");
        std::fprintf(stderr,
                     "Guest clocks %u, retired %u, I requests/refills/wait "
                     "%u/%u/%u, D requests/refills/wait %u/%u/%u\n",
                     counters[0], counters[1], counters[2], counters[3],
                     counters[4], counters[5], counters[6], counters[7]);
        send('r');
        for (unsigned i = 0; i < expected.size(); ++i)
        {
            const auto actual = receive();
            if (actual != expected[i])
            {
                std::fprintf(stderr, "Pixel (%u, %u) expected %u, got %u\n",
                             i % width, i / width, expected[i], actual);
                fail("Frame mismatch");
            }
        }
        send('?');
        expect(marker);
        progress();
        std::printf("Verified %zu indexed bytes over UART\n", expected.size());
    }
};
} // namespace

int main(int argc, char **argv)
try
{
    if (argc == 2 && std::string_view(argv[1]) == "--model")
    {
        std::puts(MODEL_CONFIG);
        return 0;
    }
#ifdef CACHED_POWER
#ifdef CACHED_SD
    const char *sd_path = nullptr;
    std::string_view sd_fault;
    if (argc > 2 && std::string_view(argv[1]) == "--sd")
    {
        sd_path = argv[2];
        argv += 2;
        argc -= 2;
        if (argc > 2 && std::string_view(argv[1]) == "--sd-fault")
        {
            sd_fault = argv[2];
            argv += 2;
            argc -= 2;
        }
    }
#endif
    const bool meter_fixture =
        argc > 1 && std::string_view(argv[1]) == "--meter-fixture";
    if (meter_fixture)
    {
        ++argv;
        --argc;
    }
#endif
#ifdef CACHED_FLASH
    if (argc < 4 || std::string_view(argv[1]) != "--flash")
        throw std::runtime_error(
            "Expected --flash SLOT [--panel] --console ...");
    const char *slot = argv[2];
    bool wait_panel = std::string_view(argv[3]) == "--panel";
    argv += 2 + wait_panel;
    argc -= 2 + wait_panel;
#endif
#ifdef CACHED_ETHERNET
    const char *wire = nullptr;
    if (argc >= 4 && std::string_view(argv[1]) == "--wire")
    {
        wire = argv[2];
        argv += 2;
        argc -= 2;
    }
    const std::string_view link = argc >= 3 ? argv[1] : "";
    const bool peer = link == "--mii" || link == "--mii-10";
    if (peer || link == "--mii-off")
    {
        ++argv;
        --argc;
        if (std::string_view(argv[1]) != "--console")
            throw std::runtime_error("Expected --console after MII mode");
    }
#else
    constexpr bool peer = false;
#endif
#ifdef CACHED_FLASH
    if (argc < 6 || std::string_view(argv[1]) != "--console")
        throw std::runtime_error("Expected a console stop condition");
#endif
    std::optional<uint32_t> profile_pc;
    const char *profile_file = nullptr;
    if (argc >= 8 && std::string_view(argv[argc - 3]) == "--profile-pc" &&
        (std::string_view(argv[1]) == "--demo1-timed" ||
         std::string_view(argv[argc - 5]) == "--cycles"))
    {
        profile_pc = ConsoleEvents::address(argv[argc - 2]);
        profile_file = argv[argc - 1];
        if (!profile_pc || !*profile_file)
        {
            std::fputs("Invalid profile PC or file\n", stderr);
            return 1;
        }
        argc -= 3;
    }
    const bool data_port =
        argc == 2 && std::string_view(argv[1]) == "--data-port";
    uint64_t limit = UINT64_MAX;
    const bool console =
        RESET_PC == 0 && argc >= 2 && std::string_view(argv[1]) == "--console";
    std::string_view prompt, burst;
    const char *pin_file = nullptr, *dialog_file = nullptr;
    const bool rom_only =
        data_port ||
        (console && (argc == 6 ||
                     (argc >= 3 && (std::string_view(argv[2]) == "--pins" ||
                                    std::string_view(argv[2]) == "--events"))));
    bool preload = false;
    uint32_t frame_limit = 0;
    int event_arg = 0;
    const char *frame_pc = nullptr;
    if (console)
    {
        int i = rom_only ? 2 : 3;
        const int stop = argc - 4;
        if (ConsoleEvents::available && !rom_only && i < stop &&
            std::string_view(argv[i]) == "--preload")
        {
            preload = true;
            ++i;
        }
        if (ConsoleEvents::available && i + 2 <= stop &&
            std::string_view(argv[i]) == "--pins" && *argv[i + 1])
        {
            pin_file = argv[i + 1];
            i += 2;
        }
        if (!rom_only && i + 3 <= stop &&
            std::string_view(argv[i]) == "--exchange" && *argv[i + 1] &&
            *argv[i + 2])
        {
            prompt = argv[i + 1];
            burst = argv[i + 2];
            i += 3;
        }
        else if (!rom_only && i + 2 <= stop &&
                 std::string_view(argv[i]) == "--dialog")
        {
            dialog_file = argv[i + 1];
            i += 2;
        }
        if (ConsoleEvents::available && i + 3 <= stop &&
            std::string_view(argv[i]) == "--events")
        {
            event_arg = i;
            i += 3;
            if (i + 2 == stop && std::string_view(argv[i]) == "--frame-pc")
            {
                frame_pc = argv[i + 1];
                i += 2;
            }
        }
        std::string_view count(argv[argc - 1]);
        const auto end = count.data() + count.size();
        const auto parsed = std::from_chars(count.data(), end, limit);
        bool valid_stop = false;
        if (i == stop)
        {
            const std::string_view option(argv[stop]), value(argv[stop + 1]);
            if (option == "--stop-on-line")
                valid_stop = UartStopLine::valid(value);
            else if (frame_pc && option == "--stop-after-frames")
            {
                const auto last = value.data() + value.size();
                auto result = std::from_chars(value.data(), last, frame_limit);
                valid_stop = result.ec == std::errc{} && result.ptr == last &&
                             frame_limit != 0;
            }
        }
        if (i != stop || std::string_view(argv[2]) == "--preload" ||
            prompt.find_first_of("\r\n") != std::string_view::npos ||
            !valid_stop || std::string_view(argv[argc - 2]) != "--cycles" ||
            parsed.ec != std::errc{} || parsed.ptr != end || !limit)
        {
            std::fprintf(
                stderr,
                "Usage: %s --console [image.bin] %s[--exchange PROMPT "
                "BYTES | --dialog FILE]%s (--stop-on-line LINE | "
                "--stop-after-frames N) --cycles N [--profile-pc HEX FILE]\n",
                argv[0],
                ConsoleEvents::available ? "[--preload] [--pins FILE] " : "",
                ConsoleEvents::available
                    ? " [--events FILE HEX_PC[,HEX_PC...] [--frame-pc HEX_PC]]"
                    : "");
            return 1;
        }
    }
    const bool map = (RESET_PC == 0 || simulate_lcd) && argc == 3 &&
                     std::string_view(argv[1]) == "--map";
    const bool handshake_only = argc == 4 &&
                                std::string_view(argv[1]) == "--boot-smoke" &&
                                std::string_view(argv[3]) == "--handshake-only";
    const bool smoke =
        handshake_only ||
        (argc == 3 && std::string_view(argv[1]) == "--boot-smoke");
    const bool require_tp1 =
        argc == 5 && std::string_view(argv[4]) == "--require-tp1";
    const bool game =
        (argc == 4 || require_tp1) && std::string_view(argv[1]) == "--game";
    const bool bars =
        simulate_lcd && argc == 3 && std::string_view(argv[1]) == "--lcd-bars";
    const bool demo1 = (argc == 4 || (simulate_lcd && argc == 5)) &&
                       std::string_view(argv[1]) == "--demo1";
    const bool replay_full = argc == 5 && std::string_view(argv[4]) == "--full";
    const bool replay_wait = argc == 5 && std::string_view(argv[4]) == "--wait";
    const bool replay_host =
        replay_wait || (argc == 5 && std::string_view(argv[4]) == "--host");
    const bool replay = simulate_lcd &&
                        (argc == 4 || replay_full || replay_host) &&
                        std::string_view(argv[1]) == "--demo1-replay";
    const bool profile = (argc == 6 || argc == 7) &&
                         std::string_view(argv[1]) == "--demo1-profile";
    const bool prefix = argc == (profile ? 7 : 6) &&
                        std::string_view(argv[argc - 1]) == "--short";
    const bool timed = profile
                           ? (argc == 6 || prefix)
                           : (argc == 3 || argc == 5 || prefix) &&
                                 std::string_view(argv[1]) == "--demo1-timed";
    if (profile_pc && !((console && ConsoleEvents::available && !rom_only) ||
                        (timed && !profile && argc >= 5)))
    {
        std::fputs("Invalid profile mode\n", stderr);
        return 1;
    }
    if (!console && !map && !((smoke || data_port) && RESET_PC == 0) &&
        !((game || demo1 || timed || bars || replay) && RESET_PC == DDR_BASE))
    {
        std::fprintf(
            stderr, "Usage: %s %s\n", argv[0],
            RESET_PC == 0
                ? "--boot-smoke image.bin [--handshake-only] | --data-port | "
                  "--map image.bin | --console [image.bin] --stop-on-line LINE "
                  "--cycles N"
                : "--game image.bin frame.idx [--require-tp1] | "
                  "--demo1 image.bin reference_dir | "
                  "--demo1-timed image.bin [reference_dir frames.csv "
                  "[--short] [--profile-pc HEX FILE]] | "
                  "--demo1-profile image.bin reference_dir "
                  "frames.csv metrics.csv [--short]");
        if (simulate_lcd)
            std::fprintf(stderr, "LCD options: --map image.bin | "
                                 "--lcd-bars image.bin | --demo1 "
                                 "image.bin reference_dir frame1.rgb565 | "
                                 "--demo1-replay image.bin reference_dir "
                                 "[--host | --wait | --full]\n");
        return 1;
    }
    // A failed replay must never leave a previous run looking current.
    std::ofstream trace, metrics;
    if (profile_pc &&
        ((timed && std::string_view(argv[4]) == profile_file) ||
         (event_arg && std::string_view(argv[event_arg + 1]) == profile_file)))
    {
        std::fputs("Invalid profile file: same as trace\n", stderr);
        return 1;
    }
    if (timed && argc >= 5)
    {
        trace.open(argv[4]);
        if (!trace)
        {
            std::fprintf(stderr, "Cannot open DEMO1 trace %s\n", argv[4]);
            return 1;
        }
    }
    if (profile || profile_pc)
    {
        const char *file = profile ? argv[5] : profile_file;
        metrics.open(file);
        if (!metrics)
        {
            std::fprintf(stderr, "Cannot open TP1 metrics %s\n", file);
            return 1;
        }
    }
    auto image = rom_only ? Image{} : load_rom(argv[2], IMAGE_SIZE);
    if ((!rom_only && image.empty()) || !std::ifstream("boot.mem"))
    {
        std::fprintf(stderr, "Missing boot.mem or required game image\n");
        return 1;
    }
    Frame expected;
    if (smoke)
    {
        for (unsigned i = 0; i < expected.size(); ++i)
        {
            const auto x = i % width;
            expected[i] = x + (x >> 8) + 17 * (i / width);
        }
    }
    else if (game)
    {
        std::ifstream input(argv[3], std::ios::binary);
        if (!input.read(reinterpret_cast<char *>(expected.data()),
                        expected.size()) ||
            input.peek() != EOF)
        {
            std::fprintf(stderr, "Expected exactly %zu bytes in %s\n",
                         expected.size(), argv[3]);
            return 1;
        }
    }

    VerilatedContext context;
    context.threads(1);
    Soc soc(&context);
    std::optional<PinScript> pins;
#ifdef CACHED_CONSOLE
    if (pin_file)
    {
        std::ifstream input(pin_file);
        try
        {
            pins.emplace(input, INPUTS_BITS, std::cerr);
        }
        catch (const std::invalid_argument &e)
        {
            std::fprintf(stderr, "%s\n", e.what());
            return 1;
        }
    }
#endif
#ifdef CACHED_POWER
    // Explicit test stimulus only. Without it the simulated ADC stays offline.
    // Input 3500/512, external 0, core I/V 256/1360, BRAM 1360, aux 2457, die
    // 2480.
    soc.sample_valid = meter_fixture;
    soc.sample_data[0] = 0x00200dacu;
    soc.sample_data[1] = 0x05501000u;
    soc.sample_data[2] = 0x9b099955u;
#endif
    Board board(soc, limit, pins ? &*pins : nullptr);
#ifdef CACHED_FLASH
    board.load_slot(slot);
#ifdef CACHED_SD
    board.load_card(sd_path, sd_fault);
#endif
#endif
#ifdef CACHED_ETHERNET
    board.mii_divider(link == "--mii-off" ? 0 : link == "--mii-10" ? 10 : 1);
    if (wire)
        board.capture_wire(wire);
#endif
    Tp1Profile samples;
    if (profile_pc)
        board.profile_at(*profile_pc, samples);
    if (console)
    {
        UartDialog dialog;
        if (dialog_file && !dialog.open(dialog_file, true))
        {
            std::fputs("Invalid UART dialog\n", stderr);
            return 1;
        }
        ConsoleEvents events;
        if (event_arg &&
            !events.open(argv[event_arg + 1], argv[event_arg + 2], frame_pc))
        {
            std::fprintf(stderr, "Invalid event path or PC list\n");
            return 1;
        }
        board.console(image, argv[argc - 3], prompt, burst,
                      event_arg ? &events : nullptr, dialog, preload,
                      frame_limit, peer);
#ifdef CACHED_FLASH
        board.finish_flash(wait_panel);
#endif
#ifdef CACHED_ETHERNET
        if (wire)
            board.finish_wire();
        if (peer)
            board.network(event_arg ? &events : nullptr);
#endif
        if (event_arg)
            events.close();
    }
    else if (map)
        board.check_map(image);
    else if (data_port)
        board.check_data_port();
    else if (smoke)
        board.boot(image, handshake_only);
    else
        board.ddr.preload(image);
    if (bars)
        board.check_bars();
    else if (replay)
        board.check_replay(argv[3], replay_host, replay_full, replay_wait);
    else if (demo1 || timed)
        board.check_demo1(argc >= 4 ? argv[3] : nullptr,
                          demo1 && argc == 5 ? argv[4] : nullptr,
                          trace.is_open() ? &trace : nullptr, prefix,
                          profile ? &metrics : nullptr);
    else if (game || (smoke && !handshake_only))
        board.check(expected, smoke, require_tp1);
    soc.final();
    if (profile_pc)
    {
        if (samples.empty())
        {
            std::fputs("Profile PC never retired\n", stderr);
            return 1;
        }
        samples.write(metrics);
        metrics.close();
        if (!metrics)
        {
            std::fputs("Cannot save PC profile\n", stderr);
            return 1;
        }
    }
}
catch (const std::runtime_error &e)
{
    std::fprintf(stderr, "%s\n", e.what());
    return 1;
}
