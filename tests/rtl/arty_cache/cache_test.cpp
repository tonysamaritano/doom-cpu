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
constexpr unsigned queued = 16 + 1; // Command FIFO and DDR output register.
constexpr unsigned outstanding = 16;
struct Word
{
    unsigned addr, data = 0, mask = 0;
};

struct Expected
{
    Word word;
    bool miss;
    unsigned beats = 0;
};

enum class Kind
{
    Store,
    Instruction,
    Data
};

struct Command
{
    Word word;
    Kind kind;
};

struct Reply
{
    unsigned due;
    Kind kind;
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
    // Observe stores at two distinct boundaries. A load must see posted
    // bytes immediately, but only writes accepted by DDR survive reset.
    using Memory = std::unordered_map<unsigned, unsigned>;
    Memory visible, memory;
    std::array<unsigned, 1024> itags;
    std::array<unsigned, 512> dtags;
    std::deque<Word> i_requests, d_requests;
    std::deque<Expected> i_replies, d_replies;
    std::deque<Command> commands;
    std::deque<Reply> replies;
    unsigned max_inflight = 0;
    unsigned read_bursts = 0;
    bool stall = false, block_requests = false, block_replies = false;
    bool burst = false;
    std::array<unsigned, 7> held{};

    static unsigned get(const Memory &memory, unsigned addr)
    {
        auto it = memory.find(addr);
        return it == memory.end() ? (addr * 0x9e3779b9u) ^ (addr >> 2)
                                  : it->second;
    }

    static void store(Memory &memory, Word word)
    {
        unsigned value = get(memory, word.addr);
        for (unsigned b = 0; b < 4; ++b)
            if ((word.mask >> b) & 1)
            {
                const unsigned mask = 0xffu << (8 * b);
                value = (value & ~mask) | (word.data & mask);
            }
        memory[word.addr] = value;
    }

    template <size_t N>
    void accept(std::deque<Word> &requests, std::deque<Expected> &expected,
                std::array<unsigned, N> &tags)
    {
        Word request = requests.front();
        requests.pop_front();
        bool miss = false;
        if (!request.mask)
        {
            const unsigned line = request.addr >> 6;
            auto &entry = tags[line % N];
            miss = entry != line;
            entry = line;
            request.data = get(visible, request.addr);
        }
        expected.push_back({request, miss});
    }

    void reply(std::deque<Expected> &queue, unsigned data)
    {
        check(!queue.empty(), "unsolicited reply");
        const auto expected = queue.front();
        queue.pop_front();
        check(!expected.miss && !expected.beats, "reply before refill");
        if (expected.word.mask)
        {
            store(visible, expected.word);
            commands.push_back({expected.word, Kind::Store});
        }
        else
            check(data == expected.word.data, "wrong or reordered word");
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
        // A store response reflects the preceding edge's enqueue. A miss
        // grant on this edge follows it, even when both ports are busy.
        if (dut.d_rsp_valid)
            reply(d_replies, dut.d_rsp_data);
        if (dut.i_miss || dut.d_miss)
        {
            check(!(dut.i_miss && dut.d_miss), "overlapping line grants");
            auto &port = dut.i_miss ? i_replies : d_replies;
            check(!port.empty() && port.front().miss, "spurious refill");
            auto &request = port.front();
            request.miss = false;
            request.beats = 4;
            const unsigned line = request.word.addr & ~63u;
            const auto kind = dut.i_miss ? Kind::Instruction : Kind::Data;
            for (unsigned beat = 0; beat < 4; ++beat)
                commands.push_back({{line + beat * 16}, kind});
        }
        if (dut.i_valid && dut.i_ready)
            accept(i_requests, i_replies, itags);
        if (dut.d_valid && dut.d_ready)
        {
            check(d_replies.empty(), "overlapping data requests");
            accept(d_requests, d_replies, dtags);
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
            const auto kind = replies.front().kind;
            replies.pop_front();
            if (kind != Kind::Store)
            {
                auto &port = kind == Kind::Instruction ? i_replies : d_replies;
                check(!port.empty() && port.front().beats, "extra refill beat");
                --port.front().beats;
            }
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
        check(!commands.empty(), "unsolicited DDR transfer");
        const auto [word, kind] = commands.front();
        commands.pop_front();
        check(bool(dut.req_write) == (kind == Kind::Store) &&
                  (word.addr & ~15u) == addr,
              "DDR transfer passed an older store or refill");
        // The first refill has enough latency to expose four outstanding
        // requests. Later traffic varies stalls and ordered return times.
        Reply result{tick + (read_bursts < 4 ? 8u : 1u + unsigned(rng() % 12)),
                     kind,
                     {}};
        if (dut.req_write)
        {
            const unsigned lane = (word.addr >> 2) & 3;
            check(dut.req_mask == word.mask << (4 * lane) &&
                      dut.req_data[lane] == word.data,
                  "wrong store data or byte enables");
            store(memory, word);
            result.words.fill(0xdeadbeef); // ACK data must never enter a line.
        }
        else
        {
            check(dut.req_mask == 0xffff, "partial refill beat");
            ++read_bursts;
            for (unsigned i = 0; i < 4; ++i)
                result.words[i] = get(memory, addr + i * 4);
        }
        replies.push_back(result);
        check(replies.size() <= outstanding, "DDR reply credits exceeded");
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
            dut.req_ready =
                !block_requests && (burst || read_bursts < 4 || rng() % 4);
            dut.rsp_valid = !dut.mem_reset && !block_replies &&
                            !replies.empty() &&
                            (burst || tick >= replies.front().due);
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
        commands.clear();
        replies.clear(); // Shared reset also cancels controller responses.
        visible = memory;
        read_bursts = max_inflight = 0;
        block_requests = block_replies = burst = stall = false;
        for (int i = 0; i < 24; ++i)
            edge();
        dut.mem_reset = 0;
        for (int i = 0; i < 12; ++i)
            edge();
        dut.reset = 0;
    }

    void wait_posted()
    {
        unsigned timeout = 20000;
        while (!d_requests.empty() || !d_replies.empty() || !stall)
        {
            check(--timeout, "data port blocked by stalled DDR");
            edge();
        }
    }

    void wait_queues(unsigned transfers, unsigned pending,
                     std::string_view failure)
    {
        unsigned timeout = 20000;
        while (commands.size() != transfers || replies.size() != pending)
        {
            check(--timeout, failure);
            edge();
        }
    }

    void drain()
    {
        unsigned timeout = 2000000;
        while (!i_requests.empty() || !i_replies.empty() ||
               !d_requests.empty() || !d_replies.empty() || !commands.empty() ||
               !replies.empty())
        {
            check(--timeout, "cache timeout");
            edge();
        }
        for (int i = 0; i < 40; ++i)
            edge();
        check(!stall && memory == visible, "missing transfer");
    }

    void posted_refill(bool fetch)
    {
        reset();
        block_requests = block_replies = true;
        const unsigned addr = fetch ? base : scratch;
        d_requests = {{addr, 0x11223344, 15},
                      {addr + 4, 0xffffffff, 15},
                      {addr, 0x55667788, 5},
                      {addr + 60, 0x91827364, 9}};
        wait_posted();
        check(commands.size() == 4 && replies.empty(), "cold store allocated");

        // The loader may jump directly to newly written code. A cold read
        // on either port must queue behind every posted byte of that line.
        auto &port = fetch ? i_requests : d_requests;
        port = {{addr}, {addr + 4}, {addr + 60}};
        wait_queues(8, 0, "refill did not queue behind posted stores");
        burst = true;
        block_requests = false;
        wait_queues(0, 8, "refill waited for a store ACK before issuing");
        // Return four poison store ACKs and four data beats without gaps.
        block_replies = false;
        drain();
        check(read_bursts == 4, "redundant cold refill");
        if (fetch)
            return;

        // Warm D hits must see the local byte update while DDR is stalled.
        // A store miss at the same index must leave the resident line intact.
        block_requests = true;
        d_requests = {{addr + 4, 0x12345678, 10},
                      {addr + 4},
                      {addr + 60},
                      {addr + 4, 0x87654321, 3},
                      {addr + 4},
                      {addr + 32768, 0xaabbccdd, 15},
                      {addr}};
        wait_posted();
        check(commands.size() == 3 && read_bursts == 4,
              "unexpected refill after posted hit");
        block_requests = false;
        d_requests = {{addr + 32768}, {addr + 4}};
        drain();
        check(read_bursts == 12, "conflict did not reload both lines");
    }

    void queue_pressure(bool cancel)
    {
        reset();
        block_requests = block_replies = true;
        burst = true;
        constexpr unsigned count = 2 * (queued + outstanding);
        for (unsigned i = 0; i < count; ++i)
            d_requests.push_back(
                {scratch + 4 * i, unsigned(rng()), 1 + i % 15});
        wait_queues(queued, 0, "command FIFO did not fill");
        for (unsigned i = 0; i < 128; ++i)
            edge();
        check(stall && commands.size() == queued && !dut.d_ready &&
                  !d_requests.empty(),
              "full command FIFO did not backpressure the CPU");

        // Let DDR accept stores but withhold all ACKs. Fill both the reply
        // tracker and the command FIFO again, this time across pointer wrap.
        block_requests = false;
        wait_queues(queued, outstanding, "did not saturate both queues");
        for (unsigned i = 0; i < 128; ++i)
            edge();
        check(!dut.req_valid && !dut.d_ready && commands.size() == queued &&
                  !d_requests.empty(),
              "unchecked posting with no return credits");
        if (cancel)
            reset();
        else
            block_replies = false;
        // On reset the accepted prefix survives and the queued tail is lost.
        // On normal release every write must reach DDR, in order, exactly once.
        for (unsigned i = 0; i < count; ++i)
            d_requests.push_back({scratch + 4 * i});
        drain();
    }

    void stalled_store_order()
    {
        reset();
        block_requests = true;
        for (unsigned i = 0; i <= queued; ++i)
            d_requests.push_back({scratch + 4 * i, i, 15});
        wait_queues(queued, 0, "expected a full command FIFO");
        // The last store is waiting for a slot. A later fetch miss must
        // not take that slot, even if both banks see space together.
        i_requests = {{base}};
        // The larger instruction bank takes longer to clear its tags.
        for (unsigned i = 0; i < 20000 && !i_requests.empty(); ++i)
            edge();
        for (unsigned i = 0; i < 128; ++i)
            edge();
        check(d_requests.empty() && d_replies.size() == 1 &&
                  i_replies.size() == 1 && i_replies.front().miss,
              "expected both banks stalled");
        block_requests = false;
        for (unsigned i = 0; i < 128 && !d_replies.empty(); ++i)
        {
            edge();
            check(d_replies.empty() ||
                      (!i_replies.empty() && i_replies.front().miss),
                  "instruction refill passed an older store");
        }
        check(d_replies.empty(), "store did not resume");
        drain();
    }

    void split_refill(bool cancel)
    {
        // Leave room for exactly two beats in the reply ring. The other
        // two must resume across wrap and precede stores posted meanwhile.
        reset();
        burst = block_requests = block_replies = true;
        constexpr unsigned prefix = outstanding - 2;
        for (unsigned i = 0; i < prefix; ++i)
            d_requests.push_back({scratch + 4 * i, unsigned(rng()), 15});
        wait_posted();
        i_requests = {{base + 60}, {base}};
        wait_queues(prefix + 4, 0, "instruction refill did not queue");
        d_requests = {{scratch, 0xabcd1234, 3}, {scratch + 4, 0xff123456, 5}};
        wait_posted();
        block_requests = false;
        wait_queues(4, outstanding, "refill did not reach the credit boundary");
        check(read_bursts == 2, "expected a split refill");
        block_replies = false;
        if (cancel)
        {
            const unsigned first_beat = tick + prefix + 1;
            while (tick < first_beat)
                edge();
            check(!i_replies.empty() && i_replies.front().beats == 3 &&
                      !replies.empty(),
                  "expected a partial line on reset");
            reset();
            i_requests = {{base + 60}, {base}};
        }
        d_requests = {{scratch}, {scratch + 4}};
        drain();
        check(read_bursts == 8, "missing I or D line after split refill");
    }

  public:
    CacheTest(unsigned cpu, unsigned mem) : cpu_period(cpu), mem_period(mem)
    {
    }

    void run()
    {
        posted_refill(true);
        posted_refill(false);
        queue_pressure(false);
        queue_pressure(true);
        stalled_store_order();
        split_refill(false);
        split_refill(true);
        reset();
        // Loader writes executable memory, verifies it, then jumps. Cover
        // all bytes, all words in a beat and the final physical address.
        for (unsigned i = 0; i < 16; ++i)
            d_requests.push_back({base + i * 4, unsigned(rng()), 15});
        d_requests.push_back({base + offset - 3, 0xb5f61a00, 15});
        drain();
        check(!read_bursts, "store miss must not allocate");
        max_inflight = 0;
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
            block_requests = i == 0;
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
