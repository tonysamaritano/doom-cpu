#pragma once

#include "pico_lcd.h"
#include <algorithm>
#include <charconv>
#include <cstdint>
#include <fstream>
#include <optional>
#include <stdexcept>
#include <string_view>
#include <vector>

// Observe the inputs to each CPU edge without a guest probe or another eval.
class ConsoleEvents
{
    std::ofstream out;
    std::vector<uint32_t> watch;
    std::optional<uint32_t> frame_pc;
    uint64_t sampled_frames = 0;
    bool handler = false, resuming = false, uart = false;
    bool waiting_for_panel = false;
    uint32_t displayed = 0;
    unsigned stop_samples = 0;
    uint8_t tx_byte = 0;

    // Panel pins settle after eval. Keep the same pre-edge timestamp and
    // counters for both the CPU inputs and the resulting pin transitions.
    struct Edge
    {
        uint64_t count, deadline, retired, reads, writes, draws;
    } edge{};

    void record(const char *event, uint32_t pc, uint32_t value = 0)
    {
        out << edge.count << ',' << event << ',' << pc << ',' << value << ','
            << edge.deadline << ',' << edge.retired << ',' << edge.reads << ','
            << edge.writes << ',' << edge.draws << '\n';
    }

    bool watched(uint32_t pc) const
    {
        return std::find(watch.begin(), watch.end(), pc) != watch.end();
    }

  public:
    static std::optional<uint32_t> address(std::string_view field)
    {
        const auto end = field.data() + field.size();
        uint32_t pc;
        auto result = std::from_chars(field.data(), end, pc, 16);
        if (result.ec != std::errc{} || result.ptr != end || (pc & 3))
            return std::nullopt;
        return pc;
    }

    uint64_t frames() const
    {
        return sampled_frames;
    }

#ifdef CACHED_CONSOLE
    static constexpr bool available = true;
#else
    static constexpr bool available = false;
#endif

    bool open(const char *path, std::string_view pcs, const char *frame)
    {
        for (;;)
        {
            const auto comma = pcs.find(',');
            const auto pc = address(pcs.substr(0, comma));
            if (!pc)
                return false;
            watch.push_back(*pc);
            if (comma == pcs.npos)
                break;
            pcs.remove_prefix(comma + 1);
        }
        if (frame)
        {
            frame_pc = address(frame);
            if (!frame_pc || !watched(*frame_pc))
                return false;
        }
        out.open(path);
        out << "count,event,pc,value,deadline,retired,"
               "ddr_reads,ddr_writes,tp1_writes\n";
        return bool(out);
    }

    void close()
    {
        out.close();
        if (!out)
            throw std::runtime_error("Could not save console events");
        if (frame_pc && !sampled_frames)
            throw std::runtime_error("Frame PC never retired");
    }

    void packet(bool incoming, uint32_t bytes)
    {
        record(incoming ? "mii_in" : "mii_out", 0, bytes);
    }

    void start_dialog()
    {
        uart = true;
    }

    // The pin decoder returns at mid-stop. Keep observing without delaying
    // a prompt reply or advancing past the simulation's final marker.
    void stop_bit(uint8_t byte, unsigned remaining)
    {
        if (uart)
        {
            tx_byte = byte;
            stop_samples = remaining + 1;
        }
    }

    void tft(uint32_t digest)
    {
        record("tft_end", 0, digest);
    }

    void panel(const PicoLcd &lcd)
    {
        using Event = PicoLcd::Event;
        switch (lcd.event())
        {
        case Event::None:
            break;
        case Event::ReleaseReset:
            record("lcd_reset_n", 0);
            break;
        case Event::Select:
            record("lcd_select", 0);
            break;
        case Event::SleepOut:
            record("lcd_sleep_out", 0);
            break;
        case Event::DisplayOn:
            record("lcd_on", 0);
            break;
        case Event::Clear:
            record("lcd_clear", 0);
            break;
        case Event::Pixels:
            record("lcd_pixels", 0);
            break;
        case Event::Complete:
            record("lcd_half_period", 0, lcd.half_period());
            record("lcd_end", 0, lcd.digest());
            break;
        }
    }

    // Only the console models instantiate the timer.
    template <class Model>
    void sample(const Model &soc, uint64_t retired, uint64_t reads,
                uint64_t writes, uint64_t draws,
                uint32_t (*snapshot)(const Model &))
    {
        const auto &root = *soc.rootp;
#define SOC(net) root.cached_soc__DOT__##net
#define CORE(net) SOC(processor__DOT__core__DOT__##net)
#define TIMER(net) SOC(with_console__DOT__interrupts__DOT__##net)
        edge = {TIMER(count), TIMER(deadline), retired, reads, writes, draws};

        // The first sample is still at mid-stop. A new start bit is legal
        // on the boundary itself.
        if (stop_samples)
        {
            --stop_samples;
            if (!stop_samples || !soc.tx)
            {
                record(stop_samples ? "tx_short" : "tx_end", 0, tx_byte);
                stop_samples = 0;
            }
        }
        if (soc.reset)
        {
            // The first reset edge ends this part of the dialog. Exclude
            // loader UART traffic until the next handoff.
            if (uart)
                record("reset", 0, SOC(console__DOT__transmit__DOT__level));
            uart = handler = resuming = false;
            waiting_for_panel = false;
            displayed = 0;
            return;
        }
#ifdef CACHED_STREAM
        // Observe the destination the guest requested, independently of
        // which scanout engines the bridge ultimately starts.
        if (SOC(video__DOT__accepted) && SOC(video__DOT__present))
            record("stream_present", 0, SOC(data));
#endif
#if SIMULATE_LCD && defined(CACHED_CONSOLE)
#define VIDEO(net) SOC(video__DOT__##net)
#define DISPLAY(net) VIDEO(with_lcd__DOT__display__DOT__##net)
        // A blocked PRESENT stays asserted. Report its first busy cycle
        // once, separately from the later acceptance. FRAMES advances
        // after CS rises and can coincide with the next accepted read.
        if (VIDEO(lcd_write))
            record((SOC(address) & 4) ? "palette" : "display_config", 0,
                   SOC(data));
        if (DISPLAY(idle) && DISPLAY(frames) != displayed)
        {
            displayed = DISPLAY(frames);
            record("display_idle", 0, displayed);
        }
        const bool blocked = SOC(__Vcellinp__video__req_valid) &&
                             VIDEO(present) && !DISPLAY(idle);
        if (blocked && !waiting_for_panel)
            record("present_busy", 0, DISPLAY(frames));
        waiting_for_panel = blocked;
        if (VIDEO(accepted) && VIDEO(present))
            record("present", 0, DISPLAY(frames));
#undef DISPLAY
#undef VIDEO
#endif
        // FIFO events have no retirement PC. Sample the old head even on a
        // simultaneous arrival. An empty DATA read does not consume a byte.
        if (uart && SOC(console__DOT__pop))
            record("rx_pop", 0, SOC(console__DOT__receive__DOT__front));
        if (uart && SOC(console__DOT__push))
            record("rx_push", 0, SOC(console__DOT__rx_shift));
        if (uart && SOC(console__DOT__tx_push))
            record("tx_push", 0, SOC(data) & 0xff);
        // WB retains the next architectural PC even when the stage is empty.
        if (TIMER(count) == TIMER(deadline))
            record("deadline", soc.retire_pc, soc.retire_valid);
        const bool active = CORE(commit__DOT__trap_active);
        if (active && !handler)
            record("trap", CORE(commit__DOT__trap_pc),
                   CORE(commit__DOT__trap_cause));
        if (!active && handler)
            resuming = true;
        handler = active;
        if (active &&
            SOC(__Vcellinp__with_console__DOT__interrupts__req_valid) &&
            TIMER(legal) && !TIMER(store))
            record("read", soc.retire_pc, SOC(address));
        if (CORE(fetch__DOT__out_valid) && CORE(fetch__DOT__out_ready) &&
            watched(CORE(fetch__DOT__out_pc)))
            record("issue", CORE(fetch__DOT__out_pc));
        if (soc.retire_valid)
        {
            if (!active && resuming)
            {
                record("resume", soc.retire_pc);
                resuming = false;
            }
            if (watched(soc.retire_pc))
            {
                record("retire", soc.retire_pc);
                if (frame_pc == soc.retire_pc)
                {
                    record("frame", soc.retire_pc, snapshot(soc));
                    ++sampled_frames;
                }
            }
        }
#undef TIMER
#undef CORE
#undef SOC
    }
};
