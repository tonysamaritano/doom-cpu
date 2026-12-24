#include "../peripheral_test.h"
#include "Varty_reset_test.h"
#include "rom_image.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <random>
#include <string_view>
#include <vector>

namespace
{
using Model = Varty_reset_test;
using Time = uint64_t;
// Units of 1/13 ps give exact periods for 65, 25 and 83 1/3 MHz.
constexpr Time cpu = 200000, gfx = 520000, mem = 156000;
constexpr unsigned seed = 0x41525459, cold_trials = 5000;
constexpr unsigned mixed_rounds = 42, bridge_controls = 16;
constexpr unsigned status = (0x23000000 - 0x20000000) / 4;

// The controller accepts one 16-byte beat per edge apart from periodic
// stalls. Preserve committed bytes across reset but cancel all 11 reply slots.
// UberDDR3 8421f916, ddr3_controller.v:2141-2165 clears the reply pipeline
// on controller reset. In the synthetic calibration-only cases we assume
// the same cancellation. A longer local reset cannot flush a live PHY.
class Memory
{
    struct Reply
    {
        bool valid = false;
        std::array<uint32_t, 4> data{};
    };
    std::array<Reply, 11> pending{};
    unsigned tail = 0, phase = 0;
    std::vector<uint32_t> words;

  public:
    explicit Memory(const char *guest) : words(load_rom(guest, 1 << 20))
    {
        check(!words.empty(), "Missing reset guest");
        words.resize(1 << 26);
    }

    uint32_t &loops()
    {
        return words[status];
    }

    void prepare(Model &dut)
    {
        if (!dut.mem_run || !dut.calibrated)
            pending = {};
        auto &slot = pending[tail];
        tail = (tail + 1) % pending.size();
        dut.rsp_valid = slot.valid;
        if (slot.valid)
            for (unsigned i = 0; i < 4; ++i)
                dut.rsp_data[i] = slot.data[i];
        dut.req_ready = dut.mem_run && dut.calibrated && (++phase & 15) != 0;
        slot.valid = dut.req_valid && dut.req_ready;
        if (!slot.valid)
            return;
        auto *line = words.data() + 4 * dut.req_addr;
        std::copy_n(line, 4, slot.data.begin());
        if (dut.req_write)
        {
            for (unsigned lane = 0; lane < 16; ++lane)
                if ((dut.req_mask >> lane) & 1)
                {
                    const uint32_t mask = 0xffu << (8 * (lane % 4));
                    auto &word = line[lane / 4];
                    word = (word & ~mask) | (dut.req_data[lane / 4] & mask);
                }
            if (words[status + 1])
            {
                std::fprintf(stderr, "Reset guest error %08x\n",
                             words[status + 1]);
                std::exit(EXIT_FAILURE);
            }
        }
    }
};

class Probe
{
    Model &dut;
    Memory memory;
    std::mt19937_64 random{seed};
    Time next_cpu = random() % cpu, next_gfx = random() % gfx;
    Time next_mem = random() % mem;
    Time gfx_arrival = 0, cpu_arrival = 0;
    unsigned high = 0, cycles = 0;
    unsigned capture = 0, spi = 0, stalled = 0, reads = 0, fills = 0, full = 0;
    unsigned mixed = 0, high_reads = 0;

    // Treat coincident edges as one event. Each delayed copy of mem_run
    // needs just one queue slot: the maximum delay is one controller period.
    void step()
    {
        const auto now = std::min({next_cpu, next_gfx, next_mem});
        const bool c = next_cpu == now, g = next_gfx == now,
                   m = next_mem == now;
        if (now >= gfx_arrival)
            dut.cal_gfx = dut.mem_run;
        if (now >= cpu_arrival)
            dut.cal_cpu = dut.mem_run;
        const bool previous = dut.mem_run;
        const bool trained = dut.calibrated && !dut.controller_reset;
        if (m)
            memory.prepare(dut);
        dut.cpu_clk = c;
        dut.gfx_clk = g;
        dut.clk = m;
        dut.eval();
        dut.cpu_clk = dut.gfx_clk = dut.clk = 0;
        dut.eval();
        if (c)
        {
            next_cpu += cpu;
            ++cycles;
            check(!dut.running || !dut.halted, "CPU halted during reset test");
        }
        if (g)
            next_gfx += gfx;
        if (m)
        {
            next_mem += mem;
            high = trained ? high + 1 : 0;
            check(dut.mem_run == (high >= 20), "Incorrect calibration hold");
            if (previous != dut.mem_run)
            {
                gfx_arrival = now + random() % (mem + 1);
                cpu_arrival = now + random() % (mem + 1);
            }
        }
    }

    void controller_edges(unsigned count)
    {
        const auto stop = next_mem + (count - 1) * mem;
        while (next_mem <= stop)
            step();
    }

    void advance(unsigned clocks)
    {
        const auto stop = cycles + clocks;
        while (cycles < stop)
            step();
    }

    void wait_for(const CData &signal, unsigned limit)
    {
        const auto stop = cycles + limit;
        while (!signal && cycles < stop)
            step();
        check(signal, "Reset guest did not reach requested interruption");
    }

    void interrupt(unsigned trial)
    {
        // Sample outstanding work just before the first low controller edge.
        while (std::min(next_cpu, next_gfx) < next_mem)
            step();
        check(dut.running && dut.gfx_ok, "Interrupted an inactive domain");
        if (trial >= cold_trials &&
            (dut.capturing || dut.spibusy || dut.stalled_go || dut.pendread ||
             dut.fifo_full))
            ++mixed;
        capture += dut.capturing;
        spi += dut.spibusy;
        stalled += dut.stalled_go;
        reads += dut.pendread;
        high_reads += dut.pending_high;
        fills += dut.filling_;
        full += dut.fifo_full;
        dut.calibrated = 0;
        const unsigned gap =
            trial % 8 < 4 ? 1 + trial % 8 : 20 + random() % 200;
        controller_edges(gap);
        dut.calibrated = 1;
        controller_edges(20);
        check(!dut.running && !dut.gfx_ok, "Reset missed a clock domain");
        // Vary the phase at each cold start while both consumers are held.
        next_cpu = next_mem - mem + 1 + random() % cpu;
        next_gfx = next_mem - mem + 1 + random() % gfx;
    }

  public:
    Probe(Model &model, const char *guest) : dut(model), memory(guest)
    {
        dut.cpu_clk = dut.gfx_clk = dut.clk = 0;
        dut.reset_n = 0;
        dut.calibrated = dut.cal_cpu = dut.cal_gfx = 0;
        dut.req_ready = dut.rsp_valid = 0;
        dut.eval();
        controller_edges(32);
        check(dut.controller_reset, "Startup released during reset");
        dut.reset_n = 1;
        // Two synchronizer samples followed by the full controller hold.
        controller_edges(2 + (1u << 19) - 1);
        check(dut.controller_reset, "Short DDR startup hold");
        controller_edges(1);
        check(!dut.controller_reset, "DDR startup did not release");
        dut.calibrated = 1;
        controller_edges(19);
        dut.calibrated = 0;
        controller_edges(1);
        dut.calibrated = 1;
    }

    void run()
    {
        unsigned trial = 0;
        for (; trial < cold_trials; ++trial)
        {
            // Start the sweep after tag clear, not during its 1024 clocks.
            wait_for(dut.filling_, 4096);
            advance(30 + random() % 371);
            interrupt(trial);
        }
        check(fills >= cold_trials / 10, "Too few cold refills interrupted");
        // Interrupt at varying offsets within the activity. The clocks and
        // routing skew are randomized again at every restart.
        auto during = [&](const CData &signal, unsigned window)
        {
            wait_for(dut.running, 64);
            wait_for(signal, 500000);
            advance(random() % window);
            interrupt(trial++);
        };
        if (dut.broken)
        {
            check(dut.ghost_done, "Late CPU reset missed phantom DDR reply");
            check(!dut.ghost_answer, "Graphics reply during cold control");
            // Select the longer reset path while both consumers are held.
            // No commands, responses or monitor inputs are forced.
            dut.broken = 2;
            for (unsigned i = 0; i < bridge_controls; ++i)
                during(dut.pending_high, 3);
        }
        else
        {
            for (unsigned i = 0; i < mixed_rounds; ++i)
            {
                during(dut.stalled_go, 600);
                during(dut.fifo_full, 128);
                during(dut.pending_high, 8);
                // A 16,000-word copy at 25 MHz takes 41,600 CPU clocks.
                during(dut.capturing, 40000);
                during(dut.spibusy, 100000);
                advance(60000 + random() % 440001);
                interrupt(trial++);
            }
            memory.loops() = 0;
            const auto stop = cycles + 1000000;
            while (!memory.loops() && cycles < stop)
                step();
        }
        std::printf("seed %x, %u resets, %u CPU clocks, guest loops %u\n"
                    "mixed %u capture %u SPI %u stalled GO %u read %u high %u "
                    "refill %u full %u\n"
                    "ghost_answer %u ghost_done %u extra_gpop %u extra_mpop %u "
                    "stray_sram %u\n",
                    seed, trial, cycles, memory.loops(), mixed, capture, spi,
                    stalled, reads, high_reads, fills, full, dut.ghost_answer,
                    dut.ghost_done, dut.extra_gpop, dut.extra_mpop,
                    dut.stray_sram);
        check(!dut.extra_gpop && !dut.extra_mpop, "Unmatched FIFO pop");
        if (dut.broken)
            check(high_reads >= bridge_controls / 2 && dut.ghost_answer,
                  "Late CPU reset missed phantom graphics reply");
        else
        {
            check(!dut.ghost_answer && !dut.ghost_done,
                  "Unmatched completion during reset");
            check(mixed >= 200 && capture >= 24 && spi >= 24 && stalled >= 24 &&
                      reads >= 24 && high_reads >= 24 && full >= 24,
                  "Missing mixed-traffic reset coverage");
            check(memory.loops(), "Post-reset guest did not complete");
        }
    }
};
} // namespace

int main(int argc, char **argv)
{
    const bool broken = argc == 3 && std::string_view(argv[2]) == "--broken";
    check(argc == 2 || broken, "Usage: arty_reset_test guest.bin [--broken]");
    VerilatedContext context;
    context.randReset(2);
    context.randSeed(seed);
    Model dut{&context};
    dut.broken = broken;
    Probe(dut, argv[1]).run();
    dut.final();
}
