#include "../peripheral_test.h"
#include "Varty_cache.h"
#include <array>
#include <deque>
#include <random>
#include <unordered_map>

namespace
{
constexpr unsigned base = 0x20000000, scratch = 0x22000000;
constexpr unsigned offset = 0x0fffffff;
struct Word
{
    unsigned addr, data = 0, mask = 0;
};

struct Reply
{
    unsigned due;
    std::array<unsigned, 4> words;
};

class CacheTest
{
    VerilatedContext context;
    Varty_cache dut{&context};
    std::mt19937 rng{22917};
    // Independent clocks. Sample both buses before either edge, including
    // when the two rising edges fall at precisely the same instant.
    unsigned cpu_period, mem_period, cpu_edge = 0, mem_edge = 1, tick = 0;
    std::unordered_map<unsigned, unsigned> memory;
    std::array<unsigned, 1024> itags;
    std::array<unsigned, 512> dtags;
    std::deque<Word> i_requests, d_requests, i_replies, d_replies;
    std::deque<Reply> replies;
    unsigned reads_left = 0, beat = 0;
    unsigned i_fills = 0, d_fills = 0;
    unsigned max_inflight = 0;
    bool store_due = false, awaiting_ack = false;
    unsigned read_bursts = 0;
    bool stall = false, freeze = false;
    std::array<unsigned, 7> held{};

    unsigned get(unsigned addr) const
    {
        auto it = memory.find(addr);
        return it == memory.end() ? (addr * 0x9e3779b9u) ^ (addr >> 2)
                                  : it->second;
    }

    template <size_t N>
    void accept(std::deque<Word> &requests, std::deque<Word> &expected,
                std::array<unsigned, N> &tags, unsigned &fills)
    {
        Word request = requests.front();
        requests.pop_front();
        if (!request.mask)
        {
            const unsigned line = request.addr >> 6;
            auto &entry = tags[line % N];
            fills += entry != line;
            entry = line;
            request.data = get(request.addr);
        }
        expected.push_back(request);
    }

    static void reply(std::deque<Word> &queue, unsigned data)
    {
        check(!queue.empty(), "unsolicited reply");
        auto word = queue.front();
        queue.pop_front();
        check(word.mask || data == word.data, "wrong or reordered word");
    }

    void cpu()
    {
        if (dut.reset)
        {
            check(!(dut.i_ready || dut.d_ready || dut.i_rsp_valid ||
                    dut.d_rsp_valid || dut.i_miss || dut.d_miss),
                  "CPU reset");
            return;
        }
        if (dut.i_rsp_valid)
            reply(i_replies, dut.i_rsp_data);
        if (dut.d_rsp_valid)
        {
            check(!store_due,
                  "store retired before controller acknowledgement");
            reply(d_replies, dut.d_rsp_data);
        }
        if (dut.i_miss || dut.d_miss)
        {
            check(!(dut.i_miss && dut.d_miss) && !reads_left,
                  "overlapping line grants");
            auto &port = dut.i_miss ? i_replies : d_replies;
            auto &fills = dut.i_miss ? i_fills : d_fills;
            check(!port.empty() && !port.front().mask && fills,
                  "spurious refill");
            --fills;
            beat = (port.front().addr & offset) >> 4 & ~3u;
            reads_left = 4;
        }
        if (dut.i_valid && dut.i_ready)
            accept(i_requests, i_replies, itags, i_fills);
        if (dut.d_valid && dut.d_ready)
        {
            check(d_replies.empty(), "overlapping data requests");
            store_due = dut.d_write;
            accept(d_requests, d_replies, dtags, d_fills);
        }
    }

    void controller()
    {
        ++tick;
        if (dut.mem_reset)
        {
            check(!dut.req_valid, "offer under controller reset");
            return;
        }
        if (dut.rsp_valid)
        {
            check(!replies.empty(), "response queue underflow");
            replies.pop_front();
            if (awaiting_ack)
                store_due = awaiting_ack = false;
        }
        const std::array<unsigned, 7> payload{
            dut.req_addr,    dut.req_write,   dut.req_mask,   dut.req_data[0],
            dut.req_data[1], dut.req_data[2], dut.req_data[3]};
        if (stall)
            check(dut.req_valid && payload == held,
                  "DDR payload changed while stalled");
        held = payload;
        stall = dut.req_valid && !dut.req_ready;
        if (!dut.req_valid || stall)
            return;
        const unsigned addr = base + (dut.req_addr << 4);
        // The first refill has enough latency to expose four outstanding
        // requests. Later traffic varies stalls and ordered return times.
        Reply result{tick + (read_bursts < 4 ? 8u : 1u + unsigned(rng() % 12)),
                     {}};
        if (dut.req_write)
        {
            check(!reads_left && replies.empty() && !d_replies.empty() &&
                      store_due && !awaiting_ack,
                  "unexpected DDR store");
            const auto &word = d_replies.front();
            const unsigned lane = (word.addr >> 2) & 3;
            check(word.mask && (word.addr & ~15u) == addr &&
                      dut.req_mask == word.mask << (4 * lane) &&
                      dut.req_data[lane] == word.data,
                  "wrong store address, data or byte enables");
            unsigned value = get(word.addr);
            for (unsigned b = 0; b < 4; ++b)
                if ((word.mask >> b) & 1)
                {
                    const unsigned mask = 0xffu << (8 * b);
                    value = (value & ~mask) | (word.data & mask);
                }
            memory[word.addr] = value;
            awaiting_ack = true;
        }
        else
        {
            check(reads_left && dut.req_addr == beat && dut.req_mask == 0xffff,
                  "out-of-order refill beat");
            --reads_left;
            ++beat;
            ++read_bursts;
            for (unsigned i = 0; i < 4; ++i)
                result.words[i] = get(addr + i * 4);
        }
        replies.push_back(result);
        if (max_inflight < replies.size())
            max_inflight = replies.size();
    }

    void edge()
    {
        const bool c = cpu_edge <= mem_edge;
        const bool m = mem_edge <= cpu_edge;
        dut.clk = 0;
        dut.mem_clk = 0;
        dut.i_valid = !i_requests.empty();
        dut.d_valid = !d_requests.empty();
        dut.i_addr = dut.i_valid ? i_requests.front().addr : 0;
        const Word word = dut.d_valid ? d_requests.front() : Word{};
        dut.d_addr = word.addr;
        dut.d_mask = word.mask ? word.mask : 15;
        dut.d_data = word.data;
        dut.d_write = word.mask != 0;
        if (m)
        {
            dut.req_ready = !freeze && (read_bursts < 4 || rng() % 4);
            dut.rsp_valid =
                !freeze && !replies.empty() && tick >= replies.front().due;
            for (unsigned i = 0; i < 4; ++i)
                dut.rsp_data[i] =
                    dut.rsp_valid ? replies.front().words[i] : rng();
        }
        dut.eval();
        if (c)
        {
            cpu();
            cpu_edge += cpu_period;
        }
        if (m)
        {
            controller();
            mem_edge += mem_period;
        }
        dut.clk = c;
        dut.mem_clk = m;
        dut.eval();
    }

    void reset()
    {
        dut.reset = dut.mem_reset = 1;
        itags.fill(0);
        dtags.fill(0);
        i_replies.clear();
        d_replies.clear();
        i_requests.clear();
        d_requests.clear();
        replies.clear();
        reads_left = i_fills = d_fills = 0;
        store_due = awaiting_ack = false;
        freeze = stall = false;
        for (int i = 0; i < 24; ++i)
            edge();
        dut.mem_reset = 0;
        for (int i = 0; i < 12; ++i)
            edge();
        dut.reset = 0;
    }

    void drain()
    {
        unsigned timeout = 2000000;
        while (!i_requests.empty() || !d_requests.empty() ||
               !i_replies.empty() || !d_replies.empty())
        {
            check(--timeout, "cache timeout");
            edge();
        }
        for (int i = 0; i < 40; ++i)
            edge();
        check(!reads_left && !stall && !i_fills && !d_fills && replies.empty(),
              "missing transfer");
    }

  public:
    CacheTest(unsigned cpu, unsigned mem) : cpu_period(cpu), mem_period(mem)
    {
    }

    void run()
    {
        reset();
        // Loader writes executable memory, verifies it, then jumps. Cover
        // all bytes, all words in a beat and the final physical address.
        for (unsigned i = 0; i < 16; ++i)
            d_requests.push_back({base + i * 4, unsigned(rng()), 15});
        d_requests.push_back({base + offset - 3, 0xb5f61a00, 15});
        drain();
        check(!read_bursts, "store miss must not allocate");
        for (unsigned i = 0; i < 16; ++i)
            d_requests.push_back({base + i * 4});
        drain();
        for (unsigned i = 0; i < 16; ++i)
            i_requests.push_back({base + i * 4});
        i_requests.push_back({base + offset - 3});
        drain();
        check(read_bursts == 12 && max_inflight == 4,
              "four pipelined reads per line");
        // Warm hits must stream even when two addresses are in flight.
        for (unsigned i = 0; i < 32; ++i)
            i_requests.push_back({base + (i % 16) * 4});
        for (unsigned i = 0; i < 34;)
        {
            if (cpu_edge <= mem_edge)
            {
                check(dut.i_ready && dut.i_rsp_valid == (i >= 2),
                      "warm instruction hit latency or throughput");
                ++i;
            }
            edge();
        }
        drain();
        // Every store hits, including sparse masks. Subsequent reads must
        // see only the selected new bytes without refilling.
        d_requests.push_back({scratch});
        for (unsigned i = 0; i < 128; ++i)
        {
            const unsigned addr = scratch + (i % 16) * 4;
            d_requests.push_back({addr, unsigned(rng()), 1 + i % 15});
            d_requests.push_back({addr});
        }
        drain();
        check(read_bursts == 16, "unexpected store invalidation");
        // Repeated conflicts, adjacent lines, overlapping I and D misses,
        // and a second accepted fetch while the older lookup misses.
        for (unsigned i = 0; i < 8192; ++i)
        {
            i_requests.push_back(
                {base + (i % 257) * 4 + (i % 5 == 0 ? 65536u : 0u)});
            const unsigned addr =
                scratch + (rng() % 256) * 4 + (rng() % 2) * 32768;
            d_requests.push_back({addr, unsigned(rng()),
                                  rng() % 3 ? 0u : 1u + unsigned(rng() % 15)});
        }
        drain();
        // Cold-reset both endpoints with offers held, read bursts in
        // progress and stores accepted. Preserve writes that reached DDR.
        for (int i = 0; i < 36; ++i)
        {
            reset();
            i_requests = {{base + 12}, {base + 16}};
            d_requests = {{scratch, unsigned(rng()), 3}, {scratch}};
            freeze = i == 0;
            const auto until =
                cpu_edge + ((i % 2 ? 512 : 1024) + i) * cpu_period;
            while (cpu_edge < until)
                edge();
        }
        reset();
        i_requests = {{base + 12}, {base + 16}};
        d_requests = {{scratch}, {base + 4}};
        drain();
        dut.final();
    }
};
} // namespace

int main()
{
    CacheTest(13, 10).run();
    CacheTest(3, 7).run();
    CacheTest(5, 5).run();
}
