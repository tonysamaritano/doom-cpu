#include "../peripheral_test.h"
#include "Vddr3_bench.h"
#include <array>
#include <cstdint>
#include <deque>
#include <random>
#include <set>

namespace
{
constexpr unsigned bursts = 256, samples = 32, timeout = 1024;
using Burst = std::array<uint32_t, 4>;
constexpr Burst corruption{0x80000001, 0x12345678, 0x00400000, 0xaaaaaaaa};

Burst unpack(const VlWide<4> &bus)
{
    return {bus[0], bus[1], bus[2], bus[3]};
}

class Bench
{
    VerilatedContext context;
    Vddr3_bench dut{&context};
    std::mt19937 random{1729};
    std::array<Burst, bursts> memory{};

    void clear()
    {
        dut.reset = 1;
        dut.start = dut.stall = dut.ack = 0;
        tick(dut);
        dut.reset = 0;
        check(!dut.stb && !dut.phase, "reset did not cancel the run");
    }

    void start(bool corrupt_mask = false)
    {
        dut.calibrated = 1;
        dut.stall = dut.ack = 0;
        dut.start = 1;
        tick(dut);
        dut.start = 0;
        // Model the untimed byte-enable check independently of the RTL.
        for (unsigned step = 0; step <= 32; ++step)
        {
            const bool write = !step || step % 2;
            const unsigned mask = step % 2 ? 1u << (step / 2) : 0xffff;
            const Burst data = unpack(dut.wdata);
            dut.stall = 1;
            tick(dut);
            check(dut.phase == 11 && dut.stb && dut.addr == 0 &&
                      dut.we == write && dut.wmask == mask &&
                      unpack(dut.wdata) == data,
                  "missing or unstable byte-enable probe");
            dut.stall = 0;
            tick(dut);
            check(!dut.stb, "overlapping byte-enable probes");
            for (unsigned i = 0; i < 4; ++i)
            {
                if (write)
                    check(data[i] == (step ? ~memory[0][i] : 0u),
                          "masked lanes do not challenge retained data");
                dut.rdata[i] = memory[0][i];
            }
            if (write)
                for (unsigned byte = 0; byte < 16; ++byte)
                    if (mask & (1u << byte))
                    {
                        auto &word = memory[0][byte / 4];
                        const unsigned bits = 0xffu << (8 * (byte % 4));
                        word = (word & ~bits) | (data[byte / 4] & bits);
                    }
            const bool fault = corrupt_mask && step == 2;
            if (fault)
                dut.rdata[0] ^= 0x80000000u; // A disabled lane changed.
            dut.ack = 1;
            tick(dut);
            dut.ack = 0;
            if (fault)
            {
                tick(dut);
                check(dut.phase == 7 && !dut.stb && !dut.fail_addr &&
                          unpack(dut.fail_xor) == Burst{0x80000000u, 0, 0, 0},
                      "lost byte-enable failure");
                return;
            }
        }
        check(dut.phase == 1 && dut.stb, "missing initial write");
        check(!dut.write_cycles && !dut.read_cycles && !dut.latency_cycles,
              "stale measurements at start");
    }

    // The queue holds accepted requests only. Retire the previous head
    // before enqueuing a simultaneous new transfer, including for writes.
    unsigned transfer(unsigned phase, bool inject)
    {
        const bool write = phase == 1 || phase == 3;
        const bool scattered = phase == 5;
        const unsigned total = scattered ? samples : bursts;
        std::deque<unsigned> pending;
        std::set<unsigned> regions;
        unsigned issued = 0, completed = 0, cycles = 0;
        bool measuring = false, pipelined = false, held = false;
        unsigned held_addr = 0;
        Burst held_data{};
        for (unsigned clock = 0; completed < total; ++clock)
        {
            check(clock < 8192 && dut.phase == phase,
                  "phase hung or changed before all responses");
            dut.clk = 0;
            dut.stall = clock == 0 || pending.size() == 8 || random() % 4 == 0;
            dut.ack = !pending.empty() && random() % 3 != 0;
            const unsigned reply = dut.ack ? pending.front() : 0;
            const bool fault =
                inject && dut.ack && completed == (scattered ? total - 1 : 7);
            for (unsigned i = 0; i < 4; ++i)
                dut.rdata[i] =
                    dut.ack && !write
                        ? memory[reply][i] ^ (fault ? corruption[i] : 0)
                        : random();
            dut.eval();

            const Burst data = unpack(dut.wdata);
            if (held)
                check(dut.stb && dut.addr == held_addr && data == held_data,
                      "stalled request changed");
            held = dut.stb && dut.stall;
            held_addr = dut.addr;
            held_data = data;
            if (dut.stb)
            {
                check(issued < total && dut.we == write && dut.addr < bursts &&
                          dut.wmask == 0xffff,
                      "invalid request");
                if (!scattered)
                    check(dut.addr == issued, "skipped or repeated burst");
                else
                    check(pending.empty(), "overlapping latency probes");
                measuring = true;
            }
            cycles += measuring;
            if (dut.ack)
            {
                pending.pop_front();
                ++completed;
                if (scattered)
                    measuring = false;
            }
            if (dut.stb && !dut.stall)
            {
                if (phase == 3)
                    for (unsigned i = 0; i < 4; ++i)
                        check(data[i] == ~memory[dut.addr][i],
                              "second pattern is not complementary");
                if (write)
                    memory[dut.addr] = data;
                if (scattered)
                    regions.insert(dut.addr / (bursts / samples));
                pending.push_back(dut.addr);
                pipelined |= pending.size() > 1;
                ++issued;
            }
            dut.clk = 1;
            dut.eval();
            if (fault)
            {
                check(dut.phase == 7 && !dut.stb, "missed read mismatch");
                check(dut.fail_addr == reply &&
                          unpack(dut.fail_xor) == corruption,
                      "incorrect failing burst or lane diagnostics");
                return cycles;
            }
        }
        if (phase == 1)
            check(std::set<Burst>(memory.begin(), memory.end()).size() ==
                      bursts,
                  "pattern does not distinguish addresses");
        if (scattered)
            check(regions.size() == samples, "latency probes missed regions");
        else
            check(pipelined, "stream never pipelined requests");
        return cycles;
    }

    void run(unsigned bad_phase = 0)
    {
        start();
        unsigned writes = 0, reads = 0, latency = 0;
        for (unsigned phase = 1; phase <= 5; ++phase)
        {
            const unsigned cycles = transfer(phase, phase == bad_phase);
            if (phase == bad_phase)
                return;
            if (phase == 5)
                latency = cycles;
            else if (phase == 1 || phase == 3)
                writes += cycles;
            else
                reads += cycles;
        }
        check(dut.phase == 6 && !dut.stb, "missing pass indication");
        check(dut.write_cycles == writes, "wrong write duration");
        check(dut.read_cycles == reads, "wrong read duration");
        check(dut.latency_cycles == latency, "wrong latency sum");
    }

  public:
    void test()
    {
        dut.calibrated = 0;
        clear();
        dut.start = 1;
        tick(dut);
        dut.start = 0;
        dut.calibrated = 1;
        tick(dut);
        check(!dut.phase && !dut.stb, "started before calibration");
        start(true);
        clear();
        start();
        tick(dut);
        clear(); // Cancel an accepted but unacknowledged write.
        run();
        run(); // Restart directly from pass.
        for (unsigned phase : {2u, 4u, 5u})
        {
            clear();
            run(phase);
        }

        clear();
        start();
        dut.stall = 1;
        for (unsigned i = 1; i < timeout; ++i)
        {
            tick(dut);
            check(dut.phase == 1 && dut.stb, "premature timeout");
        }
        tick(dut);
        check(dut.phase == 8 && !dut.stb, "missing stall timeout");

        // Run at one write per clock, then withhold only the final ACK.
        clear();
        start();
        tick(dut);
        dut.ack = 1;
        for (unsigned i = 1; i < bursts; ++i)
            tick(dut);
        dut.ack = 0;
        for (unsigned i = 1; i < timeout; ++i)
        {
            tick(dut);
            check(dut.phase == 1 && !dut.stb, "failed to drain final write");
        }
        tick(dut);
        check(dut.phase == 8 && !dut.stb, "missing response timeout");
        clear();
        start();
        dut.stall = dut.ack = 1;
        tick(dut);
        check(dut.phase == 10 && !dut.stb, "accepted unsolicited ACK");
        clear();
        start();
        tick(dut);
        dut.calibrated = 0;
        tick(dut);
        check(dut.phase == 9 && !dut.stb, "ignored loss of calibration");
        clear();
        run();
        dut.final();
    }
};
} // namespace

int main()
{
    Bench bench;
    bench.test();
}
