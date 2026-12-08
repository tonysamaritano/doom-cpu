#include "../peripheral_test.h"
#include "Vtexel_colormap_cache.h"
#include "verilated_cov.h"
#include <array>
#include <cstdint>
#include <optional>
#include <random>
#include <unordered_map>
#include <vector>

namespace
{
constexpr unsigned words_per_map = 64;
constexpr unsigned bytes_per_map = 4 * words_per_map;
// A and B toggle every tag bit. C differs from A only in the lowest bit.
constexpr uint32_t map_a = 0x0054ab;
constexpr uint32_t map_b = 0xffab54;
constexpr uint32_t map_c = 0x0054aa;

struct Lookup
{
    uint32_t base;
    unsigned index;
};

struct Store
{
    uint32_t base;
    unsigned word;
    unsigned mask;
    uint32_t data;
};

struct CycleInput
{
    std::optional<Lookup> lookup;
    std::optional<Store> store;
    bool grant_read = true;
    bool return_read = true;
    bool accept_response = true;
    bool reset = false;
};

struct CycleResult
{
    bool lookup_accepted;
    std::optional<unsigned> lookup_data;
    std::optional<uint32_t> read_address;
};

class CacheTest
{
  public:
    CacheTest() : dut(&context)
    {
        std::mt19937 random(1729);
        for (uint32_t base : {map_a, map_b, map_c})
        {
            for (auto &byte : maps[base])
                byte = random() & 255;
        }
        reset();
    }

    CycleResult cycle(const CycleInput &input = {})
    {
        dut.clk = 0;
        dut.reset = input.reset;
        dut.lookup_valid = input.lookup.has_value();
        if (input.lookup)
        {
            dut.lookup_base = input.lookup->base;
            dut.lookup_index = input.lookup->index;
        }
        dut.lookup_rsp_ready = input.accept_response;
        dut.snoop_valid = input.store.has_value();
        dut.snoop_base = input.store ? input.store->base : 0;
        dut.snoop_mask = input.store ? input.store->mask : 0;
        dut.read_ready = input.grant_read && !input.store;
        dut.read_rsp_valid = pending_data && input.return_read;
        dut.read_rsp_data = pending_data.value_or(0);
        dut.eval();

        CycleResult result{};
        result.lookup_accepted = dut.lookup_ready && dut.lookup_valid;
        if (dut.refill_active)
            check(!result.lookup_accepted,
                  "active refill admitted another lookup");
        if (dut.lookup_rsp_valid)
            result.lookup_data = dut.lookup_rsp_data;
        if (dut.read_valid)
            result.read_address = dut.read_address;
        if (pending_data)
            check(!result.read_address,
                  "outstanding read allowed another SRAM offer");
        if (stalled_address && !input.reset)
            check(result.read_address == stalled_address,
                  "held SRAM read changed");
        if (input.reset)
            check(!dut.lookup_ready && !result.lookup_data &&
                      !result.read_address,
                  "reset leaked a cache handshake");
        if (dut.read_rsp_valid || input.reset)
            pending_data.reset();
        if (result.read_address && dut.read_ready)
        {
            uint32_t address = *result.read_address;
            reads.push_back(address);
            pending_data = word(address >> 6, address & (words_per_map - 1));
        }
        stalled_address = dut.read_ready ? std::nullopt : result.read_address;
        if (input.store)
        {
            const auto &store = *input.store;
            auto &bytes = maps.at(store.base);
            for (unsigned lane = 0; lane < 4; ++lane)
            {
                if (store.mask & (1u << lane))
                    bytes.at(4 * store.word + lane) =
                        (store.data >> (8 * lane)) & 255;
            }
        }

        tick(dut);
        return result;
    }

    void reset()
    {
        CycleInput input;
        input.reset = true;
        cycle(input);
        auto idle = cycle();
        check(!idle.lookup_data && !idle.read_address,
              "reset left a lookup active");
    }

    void start(Lookup lookup, std::optional<Store> store = {})
    {
        CycleInput input;
        input.lookup = lookup;
        input.store = store;
        auto result = cycle(input);
        check(result.lookup_accepted && !result.lookup_data,
              "idle lookup did not start");
    }

    void finish(Lookup lookup)
    {
        for (unsigned i = 0; i < 1024; ++i)
        {
            CycleInput input;
            input.grant_read = i % 4 != 1;
            input.return_read = i % 3 != 1;
            auto result = cycle(input);
            if (result.lookup_data)
            {
                check(*result.lookup_data == byte(lookup),
                      "wrong colormap byte");
                return;
            }
        }
        check(false, "lookup did not complete");
    }

    void lookup(Lookup request, bool miss)
    {
        const auto before = read_count();
        start(request);
        finish(request);
        if (miss)
            check_refill(before, request);
        else
            check(read_count() == before, "cache hit unexpectedly refilled");
    }

    Store edit(Lookup lookup, unsigned mask) const
    {
        unsigned index = lookup.index / 4;
        return {lookup.base, index, mask, ~word(lookup.base, index)};
    }

    unsigned byte(Lookup lookup) const
    {
        return maps.at(lookup.base).at(lookup.index);
    }

    size_t read_count() const
    {
        return reads.size();
    }

    void wait_for_reads(size_t count)
    {
        for (unsigned i = 0; read_count() < count && i < 1024; ++i)
            check(!cycle().lookup_data, "lookup completed before refill");
        check(read_count() == count, "SRAM read was never granted");
    }

    void check_read_sequence(size_t start, uint32_t base, unsigned count) const
    {
        for (unsigned offset = 0; offset < count; ++offset)
            check(
                reads.at(start + offset) == (base << 6) + offset,
                "refill reads did not start at word zero and advance in order");
    }

    void check_refill(size_t start, Lookup lookup) const
    {
        check(read_count() == start + words_per_map,
              "lookup did not issue exactly 64 refill reads");
        check_read_sequence(start, lookup.base, words_per_map);
    }

    void write_coverage(const char *path)
    {
        context.coveragep()->write(path);
    }

  private:
    uint32_t word(uint32_t base, unsigned index) const
    {
        const auto &bytes = maps.at(base);
        uint32_t result = 0;
        for (unsigned lane = 0; lane < 4; ++lane)
            result |= uint32_t{bytes.at(4 * index + lane)} << (8 * lane);
        return result;
    }

    VerilatedContext context;
    Vtexel_colormap_cache dut;
    std::unordered_map<uint32_t, std::array<uint8_t, bytes_per_map>> maps;
    std::optional<uint32_t> pending_data, stalled_address;
    std::vector<uint32_t> reads;
};

void lru(CacheTest &cache)
{
    cache.lookup({map_a, 0}, true);
    cache.lookup({map_b, 255}, true);
    for (unsigned i = 0; i < bytes_per_map; ++i)
    {
        cache.lookup({map_b, bytes_per_map - 1 - i}, false);
        cache.lookup({map_a, i}, false);
    }

    // The last hit touched A. Inserting C must evict B.
    cache.lookup({map_c, 125}, true);
    cache.lookup({map_a, 255}, false);
    cache.lookup({map_b, 1}, true);

    // Three maps in rotation must miss on every access. A refill makes its
    // new map most recent even if it is not accessed again after the miss.
    cache.reset();
    for (unsigned i = 0; i < 6; ++i)
    {
        cache.lookup({map_a, 4 * i}, true);
        cache.lookup({map_b, 4 * i + 1}, true);
        cache.lookup({map_c, 4 * i + 2}, true);
    }
}

void stream_hits(CacheTest &cache)
{
    cache.lookup({map_a, 0}, true);
    cache.lookup({map_b, 255}, true);
    const auto before = cache.read_count();

    // Alternate maps on every edge. Each accepted hit returns on the
    // next edge while the cache accepts the following lookup.
    std::optional<unsigned> previous;
    for (unsigned i = 0; i < bytes_per_map; ++i)
    {
        CycleInput input;
        input.lookup = Lookup{(i & 1) ? map_a : map_b, i};
        const auto result = cache.cycle(input);
        check(result.lookup_accepted && result.lookup_data == previous,
              "warm cache did not accept and deliver consecutive hits");
        previous = cache.byte(*input.lookup);
    }
    check(cache.cycle().lookup_data == previous, "last streamed hit was lost");
    check(cache.read_count() == before, "streamed hits used SRAM");

    // Hold the selected byte as a matching write invalidates its line.
    // On resumption the older byte and the other map's new lookup share an
    // edge.
    const Lookup a{map_a, 19}, b{map_b, 237};
    const auto selected = cache.byte(a);
    cache.start(a);
    CycleInput input;
    input.lookup = b;
    input.accept_response = false;
    for (unsigned i = 0; i < 4; ++i)
    {
        if (i == 1)
            input.store = cache.edit(a, 8);
        else
            input.store.reset();
        const auto held = cache.cycle(input);
        check(!held.lookup_accepted && held.lookup_data == selected,
              "held lookup response changed or admitted another lookup");
    }
    input.accept_response = true;
    const auto resumed = cache.cycle(input);
    check(resumed.lookup_accepted && resumed.lookup_data == selected,
          "cache did not resume the held response and next lookup together");
    check(cache.cycle().lookup_data == cache.byte(b),
          "resumed lookup returned the wrong byte");
    cache.lookup(a, true);

    // Reset also cancels a selected response that the consumer has held.
    cache.start(a);
    input = {};
    input.accept_response = false;
    check(cache.cycle(input).lookup_data == cache.byte(a),
          "expected held response before reset");
    cache.reset();
    cache.lookup(a, true);
}

void edit_resident(CacheTest &cache)
{
    const Lookup a{map_a, 227};
    const Lookup b{map_b, 34};
    cache.lookup(a, true);
    cache.lookup(b, true);

    CycleInput input;
    input.store = cache.edit(a, 0);
    cache.cycle(input);
    cache.lookup(a, false);
    input.store = cache.edit({map_c, 11}, 15);
    cache.cycle(input);
    cache.lookup(b, false);

    // Accepted edits invalidate the matching way only. Bytes outside the
    // write mask keep their old values in SRAM.
    input.store = cache.edit(a, 10);
    cache.cycle(input);
    cache.lookup(b, false);
    cache.lookup(a, true);
    cache.lookup({map_a, 224}, false);

    // A same-edge edit must defeat a hit and refill the updated map.
    auto before = cache.read_count();
    cache.start(b, cache.edit(b, 4));
    cache.finish(b);
    cache.check_refill(before, b);

    // If the lookup selected its byte on an earlier edge, keep that value.
    auto original = cache.byte(a);
    cache.start(a);
    input.store = cache.edit(a, 8);
    check(cache.cycle(input).lookup_data == original,
          "late edit changed a selected texel");
    cache.lookup(a, true);

    // An invalid way is preferred even when it held the most recent map.
    input.store = cache.edit(a, 1);
    cache.cycle(input);
    cache.lookup({map_c, 11}, true);
    cache.lookup(b, false);
}

void edit_during_refill(CacheTest &cache)
{
    const Lookup a{map_a, 19};
    cache.reset();
    auto before = cache.read_count();
    cache.start(a);
    cache.wait_for_reads(before + 5);

    // Delay the in-flight response beyond the matching CPU write. A dirty
    // refill must drain the one outstanding word before issuing a retry.
    CycleInput input;
    input.store = cache.edit(a, 8);
    input.return_read = false;
    check(!cache.cycle(input).lookup_data, "edit completed a partial refill");
    input.store.reset();
    check(!cache.cycle(input).lookup_data,
          "partial refill completed while awaiting reply");
    cache.finish(a);
    cache.check_read_sequence(before, map_a, 5);
    cache.check_refill(before + 5, a);

    const Lookup b{map_b, 255};
    before = cache.read_count();
    cache.start(b);
    cache.wait_for_reads(before + words_per_map);
    input.return_read = true;
    input.store = cache.edit(b, 15);
    check(!cache.cycle(input).lookup_data,
          "last refill response won over a matching edit");
    cache.finish(b);
    cache.check_read_sequence(before, map_b, words_per_map);
    cache.check_refill(before + words_per_map, b);

    // When a write wins while a read offer is held, retain that offer through
    // acceptance and drain its response before starting from word zero again.
    const Lookup c{map_c, 3};
    before = cache.read_count();
    cache.start(c);
    input.store.reset();
    input.grant_read = false;
    for (unsigned i = 0; i < 3; ++i)
    {
        auto result = cache.cycle(input);
        check(result.read_address == (map_c << 6) && !result.lookup_data,
              "stalled refill must offer word zero");
    }
    input.store = cache.edit(c, 8);
    auto result = cache.cycle(input);
    check(result.read_address == (map_c << 6) && !result.lookup_data,
          "matching store canceled a stalled read");
    cache.finish(c);
    cache.check_read_sequence(before, map_c, 1);
    cache.check_refill(before + 1, c);
}

void reset_during_refill(CacheTest &cache)
{
    const Lookup a{map_a, 2};
    const Lookup b{map_b, 131};
    cache.reset();
    cache.lookup(b, true);
    cache.start(a);
    cache.wait_for_reads(cache.read_count() + 7);
    cache.reset();
    cache.lookup(b, true);
    cache.lookup(a, true);
}
} // namespace

int main(int argc, char **argv)
{
    check(argc == 3, "expected test name and coverage path");
    CacheTest cache;
    const std::string_view test = argv[1];
    if (test == "lru")
        lru(cache);
    else if (test == "stream")
        stream_hits(cache);
    else if (test == "snoop")
    {
        edit_resident(cache);
        edit_during_refill(cache);
        reset_during_refill(cache);
    }
    else
        check(false, "unknown colormap cache test");
    cache.write_coverage(argv[2]);
}
