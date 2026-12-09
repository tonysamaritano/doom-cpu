#include "../peripheral_test.h"
#include "Vtexel_pipeline.h"
#include "texel_pipeline_regs.h"
#include "verilated_cov.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <deque>
#include <iterator>
#include <optional>
#include <random>
#include <vector>

namespace
{
constexpr uint32_t screen_width = 320;
constexpr bool combining = TEXEL_COMBINES_SPANS;
using StoreMasks = std::array<uint64_t, 16>;
constexpr uint32_t sram_base = 0x10000000;
constexpr uint32_t sram_size = 0x80000;
constexpr uint32_t sram_end = sram_base + sram_size - 1;
constexpr uint32_t source = sram_base + 0xc018;
constexpr uint32_t cmap_a = sram_base + 0x1200;
constexpr uint32_t cmap_b = sram_base + 0x23500;
constexpr uint32_t cmap_c = sram_base + 0x6da00;
constexpr uint32_t cmap_d = sram_base + 0x10500;
constexpr uint32_t dest = sram_base + 0x403a0;

enum class Draw
{
    span,
    column
};

struct Command
{
    uint32_t dest, count, pos, step, source, cmap;
    Draw draw = Draw::span;

    unsigned go_register() const
    {
        return draw == Draw::span ? TEXEL_PIPELINE_REG_SPAN_GO
                                  : TEXEL_PIPELINE_REG_COLUMN_GO;
    }
};

bool in_sram(uint64_t address)
{
    return address >= sram_base && address <= sram_end;
}

bool valid(Command command)
{
    const uint64_t last_pixel =
        uint64_t{command.dest} +
        uint64_t{command.count} *
            (command.draw == Draw::span ? 1 : screen_width);
    const uint64_t last_texture =
        uint64_t{command.source} + (command.draw == Draw::span ? 4095 : 127);
    const uint64_t last_cmap = uint64_t{command.cmap} + 255;
    return in_sram(command.dest) && in_sram(last_pixel) &&
           in_sram(command.source) && in_sram(last_texture) &&
           in_sram(command.cmap) && in_sram(last_cmap) &&
           (command.cmap % 256) == 0 &&
           (last_pixel < command.cmap || last_cmap < command.dest);
}

struct Mmio
{
    bool write;
    unsigned addr;
    uint32_t data = 0;
    unsigned mask = 15;
    bool fault = false;
};

struct MemoryRequest
{
    bool write;
    uint32_t addr, data;
    unsigned mask;

    bool operator==(const MemoryRequest &other) const
    {
        return write == other.write && addr == other.addr &&
               mask == other.mask && (!write || data == other.data);
    }
};

struct CycleInput
{
    std::optional<Mmio> mmio;
    bool grant = true;
    bool reset = false;
    std::optional<MemoryRequest> cpu_write;
};

struct CycleResult
{
    bool mmio_accepted;
    std::optional<uint32_t> mmio_data;
};

class PipelineTest
{
  public:
    PipelineTest() : dut(&context), actual(sram_size), expected(sram_size)
    {
        reset();
        seed_memory(37337);
    }

    CycleResult cycle(const CycleInput &input = {})
    {
        dut.clk = 0;
        dut.reset = input.reset;
        dut.mmio_req_valid = input.mmio.has_value();
        // The standalone MMIO configuration ignores the direct command port.
        const bool direct_pattern = (cycles & 1) != 0;
        const auto direct_word = direct_pattern ? UINT32_MAX : 0u;
        dut.command_valid = direct_pattern;
        dut.command_column = direct_pattern;
        dut.command_dest = direct_word;
        dut.command_count = direct_word;
        dut.command_pos = direct_word;
        dut.command_step = direct_word;
        dut.command_source = direct_word;
        dut.command_cmap = direct_word;
        if (input.mmio)
        {
            dut.mmio_req_write = input.mmio->write;
            dut.mmio_req_addr = input.mmio->addr;
            dut.mmio_req_data = input.mmio->data;
            dut.mmio_req_mask = input.mmio->mask;
        }
        const bool granted = input.grant && !input.cpu_write &&
                             (!alternate_grants || (cycles & 1) == 0) &&
                             (!grant_rng || ((*grant_rng)() & 7) != 0);
        dut.sram_req_ready = granted;
        dut.sram_rsp_valid = pending_sram && !input.reset;
        dut.sram_rsp_data = read_data;
        dut.sram_snoop_valid = 0;
        // Exercise the unused snoop payload bits while no write is accepted.
        dut.sram_snoop_base = (~sram_base) >> 8;
        dut.sram_snoop_mask = 0;
        dut.eval();

        const auto request = memory_request();
        const bool accepted_sram = request && dut.sram_req_ready;
        std::optional<MemoryRequest> snoop = input.cpu_write;
        if (accepted_sram && request->write)
            snoop = request;
        if (request && !granted)
            ++stalls;
        if (snoop)
        {
            dut.sram_snoop_valid = 1;
            dut.sram_snoop_base = snoop->addr >> 8;
            dut.sram_snoop_mask = snoop->mask;
            dut.eval();
            check(memory_request() == request,
                  "write snoop changed the current SRAM offer");
        }
        if (held_sram && !input.reset)
            check(request == held_sram, "backpressured SRAM offer changed");
        held_sram = !dut.sram_req_ready ? request : std::nullopt;
        // A returned word and a new request can share the edge. Changing
        // the immediate response must not create credit or change a request.
        const bool mmio_ready = dut.mmio_req_ready;
        const bool response = dut.sram_rsp_valid;
        dut.sram_rsp_valid = !response;
        dut.sram_rsp_data = ~read_data;
        dut.eval();
        check(memory_request() == request && dut.mmio_req_ready == mmio_ready,
              "SRAM response changed current request admission or payload");
        dut.sram_rsp_valid = response;
        dut.sram_rsp_data = read_data;
        dut.eval();
        if (input.reset)
            check(!dut.mmio_req_ready && !dut.mmio_rsp_valid && !request,
                  "reset leaked a transfer");
        if (input.mmio)
            check(dut.mmio_req_can_fault == input.mmio->fault,
                  "wrong MMIO fault classification");

        CycleResult result{};
        result.mmio_accepted = dut.mmio_req_ready && dut.mmio_req_valid;
        check(dut.mmio_rsp_valid ==
                  (!input.reset && pending_mmio_fault.has_value()),
              "MMIO response did not follow acceptance");
        if (dut.mmio_rsp_valid)
        {
            check(dut.mmio_rsp_fault == *pending_mmio_fault,
                  "wrong MMIO completion fault");
            result.mmio_data = dut.mmio_rsp_data;
        }
        pending_mmio_fault = result.mmio_accepted
                                 ? std::optional{input.mmio->fault}
                                 : std::nullopt;
        pending_sram = accepted_sram;
        const bool accepted_read = accepted_sram && !request->write;
        if (pending_read && accepted_read)
            ++adjacent_reads;
        pending_read = accepted_read;
        if (accepted_sram)
        {
            check((request->addr & 3) == 0 && request->mask &&
                      in_sram(request->addr) &&
                      in_sram(uint64_t{request->addr} + 3),
                  "engine SRAM request outside the aligned access contract");
            ++engine_accesses;
            if (request->write)
            {
                check_write(*request);
                engine_writes += store(actual, *request);
                ++write_masks.at(request->mask);
            }
            else
            {
                ++engine_reads;
                for (unsigned lane = 0; lane < 4; ++lane)
                {
                    if ((request->mask >> lane) & 1)
                    {
                        const auto offset = request->addr - sram_base + lane;
                        const auto lane_mask = 255u << (8 * lane);
                        read_data = (read_data & ~lane_mask) |
                                    (uint32_t{actual.at(offset)} << (8 * lane));
                    }
                }
            }
        }
        if (input.cpu_write)
        {
            store(actual, *input.cpu_write);
            store(expected, *input.cpu_write);
        }
        tick(dut);
        ++cycles;
        return result;
    }

    void reset()
    {
        CycleInput input;
        input.reset = true;
        cycle(input);
        commands.clear();
        preselected_pixel.reset();
        cycle();
        check_image();
    }

    void seed_memory(uint32_t seed)
    {
        check(commands.empty(), "reseeded SRAM with work outstanding");
        std::mt19937 random(seed);
        for (auto &byte : actual)
            byte = random() & 255;
        expected = actual;
    }

    void randomize_grants(uint32_t seed)
    {
        grant_rng.emplace(seed);
    }

    void idle(bool grant = true)
    {
        CycleInput input;
        input.grant = grant;
        cycle(input);
    }

    void send(Mmio mmio, bool grant = true)
    {
        CycleInput input;
        input.mmio = mmio;
        input.grant = grant;
        for (unsigned i = 0; i < 10000; ++i)
        {
            if (cycle(input).mmio_accepted)
                return;
        }
        check(false, "MMIO request was never accepted");
    }

    void write(unsigned reg, uint32_t value, bool grant = true)
    {
        send({true, reg, value}, grant);
    }

    uint32_t status(bool grant = true)
    {
        send({false, TEXEL_PIPELINE_REG_STATUS}, grant);
        CycleInput input;
        input.grant = grant;
        const auto value = cycle(input).mmio_data.value();
        constexpr auto fields = TEXEL_PIPELINE_STATUS_BUSY |
                                TEXEL_PIPELINE_STATUS_QUEUE_LEVEL_MASK |
                                TEXEL_PIPELINE_STATUS_ERROR;
        check((value & ~fields) == 0, "STATUS returned reserved bits");
        return value;
    }

    void stage(Command command, bool grant = true)
    {
        write(TEXEL_PIPELINE_REG_DEST, command.dest, grant);
        write(TEXEL_PIPELINE_REG_COUNT, command.count, grant);
        write(TEXEL_PIPELINE_REG_POS, command.pos, grant);
        write(TEXEL_PIPELINE_REG_STEP, command.step, grant);
        write(TEXEL_PIPELINE_REG_SOURCE, command.source, grant);
    }

    void submit(Command command, bool grant = true)
    {
        stage(command, grant);
        write(command.go_register(), command.cmap, grant);
        expect(command);
    }

    void expect(Command command)
    {
        if (valid(command))
            commands.push_back(command);
    }

    uint32_t drain()
    {
        for (unsigned i = 0; i < 20000; ++i)
        {
            const auto value = status(i % 4 != 1);
            if ((value & TEXEL_PIPELINE_STATUS_BUSY) == 0)
            {
                check((value & TEXEL_PIPELINE_STATUS_QUEUE_LEVEL_MASK) == 0,
                      "idle STATUS has queued work");
                check(commands.empty(),
                      "pipeline became idle before completing its commands");
                check_image();
                return value;
            }
        }
        check(false, "texel pipeline did not drain");
        return 0;
    }

    void check_image() const
    {
        check(engine_writes == expected_writes,
              "wrong number of accepted pixel writes");
        if (actual == expected)
            return;
        for (size_t i = 0; i < actual.size(); ++i)
        {
            if (actual[i] == expected[i])
                continue;
            std::cerr << "SRAM mismatch at " << std::hex << (sram_base + i)
                      << std::dec << ", expected " << unsigned(expected[i])
                      << ", got " << unsigned(actual[i]) << '\n';
            check(false, "SRAM differs from the draw reference");
        }
    }

    void cpu_edit(uint32_t addr, uint32_t data, unsigned mask)
    {
        CycleInput input;
        input.cpu_write = MemoryRequest{true, addr, data, mask};
        cycle(input);
    }

    uint64_t accesses() const
    {
        return engine_accesses;
    }
    uint64_t writes() const
    {
        return engine_writes;
    }

    uint64_t reads() const
    {
        return engine_reads;
    }
    uint64_t back_to_back_reads() const
    {
        return adjacent_reads;
    }
    uint64_t clocks() const
    {
        return cycles;
    }
    void alternate_sram_grants(bool enabled)
    {
        alternate_grants = enabled;
    }

    void write_coverage(const char *path)
    {
        context.coveragep()->write(path);
    }

    const StoreMasks &store_masks() const
    {
        return write_masks;
    }

    MemoryRequest next_offer(bool write_only = false)
    {
        for (unsigned i = 0; i < 1000; ++i)
        {
            if (auto request = memory_request();
                request && (!write_only || request->write))
                return *request;
            idle();
        }
        check(false, "no SRAM request appeared");
        return {};
    }

    void preserve_selected_pixel()
    {
        check(!commands.empty() && !preselected_pixel,
              "no independently selected pixel to preserve");
        preselected_pixel = reference_pixel(commands.front());
    }

    size_t remaining_commands() const
    {
        return commands.size();
    }
    uint64_t stalled_cycles() const
    {
        return stalls;
    }

  private:
    unsigned reference_pixel(const Command &command) const
    {
        // The pixel bodies of DoomGeneric's R_DrawSpan and R_DrawColumn.
        const auto index =
            command.draw == Draw::span
                ? ((command.pos >> 4) & 0x0fc0) | (command.pos >> 26)
                : (command.pos >> 16) & 127;
        const auto texel = expected.at(command.source - sram_base + index);
        return expected.at(command.cmap - sram_base + texel);
    }

    void check_write(const MemoryRequest &request)
    {
        check(!commands.empty(),
              "unexpected pixel write without an accepted command");
        if (!combining || commands.front().draw == Draw::column)
            check(!(request.mask & (request.mask - 1)),
                  "pixel store selected multiple lanes");
        for (unsigned lane = 0; lane < 4; ++lane)
        {
            if (!(request.mask & (1u << lane)))
                continue;
            check_pixel(request, lane);
        }
    }

    void check_pixel(const MemoryRequest &request, unsigned lane)
    {
        auto &command = commands.front();
        const auto pixel = preselected_pixel.value_or(reference_pixel(command));
        preselected_pixel.reset();
        const unsigned observed = (request.data >> (8 * lane)) & 255;
        if (request.addr + lane != command.dest || observed != pixel)
        {
            std::cerr << (command.draw == Draw::span ? "Span" : "Column")
                      << " pixel at " << std::hex << command.dest << " value "
                      << pixel << ", observed word at " << request.addr
                      << " data " << request.data << " mask " << request.mask
                      << " lane " << lane << std::dec << '\n';
            check(false,
                  "accepted pixel write differs from the draw reference");
        }
        expected.at(command.dest - sram_base) = pixel;
        ++expected_writes;
        if (command.count-- == 0)
        {
            check((request.mask >> (lane + 1)) == 0,
                  "pixel store crossed a command boundary");
            commands.pop_front();
        }
        else
        {
            command.dest += command.draw == Draw::span ? 1 : screen_width;
            command.pos += command.step;
        }
    }

    static unsigned store(std::vector<uint8_t> &image, MemoryRequest request)
    {
        unsigned count = 0;
        for (unsigned lane = 0; lane < 4; ++lane)
        {
            if ((request.mask >> lane) & 1)
            {
                image.at(request.addr - sram_base + lane) =
                    (request.data >> (8 * lane)) & 255;
                ++count;
            }
        }
        return count;
    }

    std::optional<MemoryRequest> memory_request() const
    {
        if (!dut.sram_req_valid)
            return std::nullopt;
        return MemoryRequest{dut.sram_req_write != 0, dut.sram_req_addr,
                             dut.sram_req_data, dut.sram_req_mask};
    }

    VerilatedContext context;
    Vtexel_pipeline dut;
    std::vector<uint8_t> actual, expected;
    std::deque<Command> commands;
    std::optional<unsigned> preselected_pixel;
    StoreMasks write_masks{};
    std::optional<std::mt19937> grant_rng;
    std::optional<MemoryRequest> held_sram;
    std::optional<bool> pending_mmio_fault;
    bool pending_sram = false, pending_read = false, alternate_grants = false;
    uint32_t read_data = 0;
    uint64_t engine_accesses = 0, engine_writes = 0, expected_writes = 0;
    uint64_t stalls = 0, cycles = 0, engine_reads = 0, adjacent_reads = 0;
};

void span_tests(PipelineTest &test)
{
    // Four source/destination byte lanes and all four output masks.
    for (unsigned lane = 0; lane < 4; ++lane)
    {
        test.submit({dest + lane, 0, 0, 0, source + lane, cmap_a});
        check(test.drain() == 0, "zero-count span set STATUS error");
    }

    // Full screen span, packed positions wrapping across 2^32, and a
    // negative step represented as modulo-2^32 arithmetic.
    test.submit({dest + 3, 319, 0xffff1010, 0x1834f7cf, source + 3, cmap_b});
    test.submit(
        {dest + 0x600, 319, 0x001f2030, 0xfedcba98, source + 0x1001, cmap_c});
    test.submit(
        {sram_end - 31, 31, 0xffffffff, 0x10203, sram_end - 4096, cmap_d});
    check(test.drain() == 0, "valid spans set STATUS error");

    // Back-to-back GO requests share the shadow fields and supply distinct
    // colormaps. The second command intentionally rewrites the same pixels.
    Command span{dest + 0xd00, 15, 0xfff00101, 0x2001c020, source, cmap_a};
    test.stage(span);
    test.write(TEXEL_PIPELINE_REG_SPAN_GO, span.cmap);
    test.expect(span);
    span.cmap = cmap_b;
    test.write(TEXEL_PIPELINE_REG_SPAN_GO, span.cmap);
    test.expect(span);
    test.drain();

    // A drained CPU palette edit has to invalidate the cached map.
    test.cpu_edit(source, 0x5b5b5b5b, 15);
    test.cpu_edit(cmap_b + 0x58, 0xaa000000, 8);
    span = {dest + 0xf00, 0, 0, 0, source, cmap_b};
    test.submit(span);
    test.drain();
    test.cpu_edit(cmap_b + 0x58, 0x07050301, 8);
    span.dest++;
    test.submit(span);
    test.drain();

    // Engine writes snoop cached colormaps too. Cache C, then draw into it
    // using a different map and read C again from a following span.
    test.cpu_edit(cmap_c + 0x58, 0xcc000000, 8);
    test.cpu_edit(cmap_a + 0x58, 0x11000000, 8);
    test.submit({dest + 0xf10, 0, 0, 0, source, cmap_c});
    test.drain();
    test.submit({cmap_c + 0x58, 3, 0, 0, source, cmap_a});
    test.submit({dest + 0xf11, 0, 0, 0, source, cmap_c});
    check(test.drain() == 0, "drawing into another map was rejected");
}

void column_tests(PipelineTest &test)
{
    // Force a unique byte across the 127-to-0 wrap. The adjacent texel
    // outside the column has a different palette entry.
    test.cpu_edit(source, 2, 1);
    test.cpu_edit(source + 124, 0x03000000, 8);
    test.cpu_edit(source + 128, 4, 1);
    test.cpu_edit(cmap_b, 0x30120000, 12);
    test.cpu_edit(cmap_b + 4, 0xe5, 1);
    test.submit(
        {dest, 2, 0x007f0000, 0x00010000, source, cmap_b, Draw::column});
    check(test.drain() == 0, "column wrap set STATUS error");
    test.submit({dest + 3, 0, 0xff800000, 0, source, cmap_b, Draw::column});
    check(test.drain() == 0, "one-pixel column set STATUS error");

    // Tallest column, negative fraction wrapping to positive, and a
    // negative step. Exercise both source and destination limits.
    test.submit({dest + 1, 199, 0xfffef7e0, 0x00021ffb, source + 1, cmap_a,
                 Draw::column});
    test.submit({dest + 2, 32, 0x00021000, 0xfff68001, source + 2, cmap_c,
                 Draw::column});
    test.submit({sram_end - screen_width, 1, 0x007f0000, 0x10000,
                 sram_end - 127, cmap_d, Draw::column});
    check(test.drain() == 0, "valid columns set STATUS error");

    // The first output edits the texel read by the next row. The palette
    // remains disjoint from both the source and destination interval.
    constexpr uint32_t alias = sram_base + 0x5400;
    test.cpu_edit(alias + 4, 0x21, 1);
    test.cpu_edit(alias + 8, 0x62, 1);
    test.cpu_edit(cmap_b + 0x20, 0x00004300, 2);
    test.cpu_edit(cmap_b + 0x40, 0xa7000000, 8);
    test.cpu_edit(cmap_b + 0x60, 0x003d0000, 4);
    test.submit(
        {alias + 8, 1, 4u << 16, 4u << 16, alias, cmap_b, Draw::column});
    check(test.drain() == 0,
          "permitted column source/destination alias was rejected");

    // Both GO modes share the queue and may change on back-to-back cycles.
    Command queued{dest + 0x2800, 2, 0xffff0000, 0x10000, source, cmap_c};
    test.stage(queued, false);
    test.write(queued.go_register(), queued.cmap, false);
    test.expect(queued);
    queued.draw = Draw::column;
    test.write(queued.go_register(), queued.cmap, false);
    test.expect(queued);
    check(test.drain() == 0, "mixed back-to-back GO sequence failed");
}

void check_store_shapes(PipelineTest &test, Command command, bool eligible)
{
    auto masks = test.store_masks();
    for (unsigned i = 0; i <= command.count;)
    {
        const unsigned lane = (command.dest + i) % 4;
        const unsigned bytes = combining && eligible
                                   ? std::min(4 - lane, command.count + 1 - i)
                                   : 1;
        ++masks[((1u << bytes) - 1) << lane];
        i += bytes;
    }
    test.submit(command);
    check(test.drain() == 0, "valid span set STATUS error");
    check(test.store_masks() == masks,
          "wrong masks for aligned and partial span stores");
}

void store_tests(PipelineTest &test)
{
    for (unsigned lane = 0; lane < 4; ++lane)
    {
        for (unsigned count = 0; count < 8; ++count)
        {
            check_store_shapes(
                test,
                {dest + lane, count, 0xffff0000, 0x04100000, source, cmap_a},
                true);
        }
    }

    // The inclusive source footprint and destination interval may touch only
    // on the overlapping cases. Either side of the footprint can combine.
    check_store_shapes(test, {source - 4, 3, 0, 0, source, cmap_a}, true);
    check_store_shapes(test, {source + 4096, 3, 0, 0, source, cmap_a}, true);
    check_store_shapes(test, {source - 3, 3, 0, 0, source, cmap_a}, false);
    check_store_shapes(test, {source + 4095, 3, 0, 0, source, cmap_a}, false);

    // The first output becomes the source of the second pixel. Deferred
    // stores would change the reference loop's behavior, so writes are
    // single-lane.
    test.cpu_edit(source + 4, 0x21, 1);
    test.cpu_edit(source + 8, 0x62, 1);
    test.cpu_edit(cmap_a + 0x20, 0x00004300, 2);
    test.cpu_edit(cmap_a + 0x40, 0xa7000000, 8);
    test.cpu_edit(cmap_a + 0x60, 0x003d0000, 4);
    check_store_shapes(
        test, {source + 8, 3, 4u << 26, 4u << 26, source, cmap_a}, false);

    // A full word must retain address, enabled lanes and data while CPU
    // or DMA holds the SRAM port.
    const Command word{dest + 0x2400, 3,      0x40100000,
                       0x20300000,    source, cmap_a};
    test.submit(word);
    const auto offered = test.next_offer(true);
    check(offered.mask == (combining ? 15u : 1u),
          "full group did not offer the expected lanes");
    const auto before = test.writes();
    for (unsigned i = 0; i < 6; ++i)
    {
        test.idle(false);
        check(test.next_offer() == offered, "stalled span store changed");
    }
    check(test.writes() == before, "stalled store changed memory");
    check(test.drain() == 0, "held span store did not finish");

    test.submit(word);
    test.next_offer(true);
    test.idle(false);
    const auto held_writes = test.writes();
    test.reset();
    check(test.drain() == 0 && test.writes() == held_writes,
          "reset committed a held store");
}

void buffered_pixel_tests(PipelineTest &test)
{
    test.cpu_edit(source, 0x21, 1);
    test.cpu_edit(cmap_a + 0x20, 0x0000e600, 2);
    const Command word{dest + 0x2800, 3, 0, 0, source, cmap_a};
    Command warmup = word;
    warmup.dest += 64;
    warmup.count = 0;

    for (bool edit : {true, false})
    {
        test.submit(warmup);
        check(test.drain() == 0, "colormap warmup failed");
        const auto before = test.writes();
        test.submit(word);
        const auto first = test.next_offer();
        check(!first.write && first.addr == source, "missing first texel read");
        test.idle();

        // Hold the next texel read while the first texel reaches the
        // warm palette and output stage. The grant stall prevents any output
        // from committing before the edit.
        const auto next = test.next_offer();
        check(!next.write && next.addr == source,
              "warm disjoint pixels did not issue adjacent reads");
        for (unsigned i = 0; i < 6; ++i)
            test.idle(false);
        check(test.writes() == before, "stalled pipeline committed a pixel");
        if (edit)
        {
            test.preserve_selected_pixel();
            const auto before_refill = test.reads();
            test.cpu_edit(cmap_a + 0x20, 0x00003900, 2);
            check(test.drain() == 0,
                  "palette edit interrupted a buffered span");
            check(test.reads() - before_refill == 64 + 3,
                  "mid-span palette miss did not refill the active map");
        }
        else
        {
            test.reset();
            check(test.drain() == 0 && test.writes() == before,
                  "reset failed to discard a partially selected span");
        }
    }
}

void alias_tests(PipelineTest &test)
{
    for (const auto draw : {Draw::span, Draw::column})
    {
        test.cpu_edit(source + 4, 0x21, 1);
        test.cpu_edit(source + 8, 0x62, 1);
        test.cpu_edit(cmap_a + 0x20, 0x00004300, 2);
        test.cpu_edit(cmap_a + 0x40, 0xa7000000, 8);
        test.cpu_edit(cmap_a + 0x60, 0x003d0000, 4);
        test.submit({dest, 0, 0, 0, source, cmap_a});
        check(test.drain() == 0, "alias test palette warmup failed");

        const unsigned shift = draw == Draw::span ? 26 : 16;
        test.submit(
            {source + 8, 1, 4u << shift, 4u << shift, source, cmap_a, draw});
        const auto first_read = test.next_offer();
        check(!first_read.write && first_read.addr == source + 4,
              "alias test did not read its first texel");
        test.idle();
        const auto first_write = test.next_offer();
        check(first_write.write && first_write.addr == source + 8 &&
                  first_write.mask == 1,
              "aliasing command offered a younger read before committing the "
              "older write");
        test.idle();
        const auto second_read = test.next_offer();
        check(!second_read.write && second_read.addr == source + 8,
              "alias test did not reread the overwritten texel");
        check(test.drain() == 0, "aliasing command did not finish");
    }
}

void throughput_tests(PipelineTest &test)
{
    test.submit({dest, 0, 0, 0, source, cmap_a});
    check(test.drain() == 0, "throughput palette warmup failed");

    for (auto draw : {Draw::span, Draw::column})
    {
        const bool span = draw == Draw::span;
        const unsigned pixels = span ? 320 : 200;
        const unsigned write_slots = span && combining ? pixels / 4 : pixels;
        const unsigned slots = pixels + write_slots;
        for (bool alternating : {false, true})
        {
            const Command command{dest + 0x1000, pixels - 1, 0xfedcba98,
                                  0xf0402020,    source,     cmap_a,
                                  draw};
            test.stage(command);
            test.alternate_sram_grants(alternating);
            const auto before = test.clocks();
            const auto target_writes = test.writes() + pixels;
            const auto before_reads = test.reads();
            const auto before_adjacent = test.back_to_back_reads();
            const auto before_accesses = test.accesses();
            test.write(command.go_register(), command.cmap);
            test.expect(command);
            while (test.writes() < target_writes &&
                   test.clocks() - before < 8 * pixels)
                test.idle();
            const auto elapsed = test.clocks() - before;
            check(test.writes() == target_writes,
                  "measured command did not finish");
            check(test.reads() - before_reads == pixels &&
                      test.accesses() - before_accesses == slots,
                  "warm command used unexpected SRAM slots");
            if (!alternating)
                check(test.back_to_back_reads() > before_adjacent,
                      "disjoint command did not issue consecutive texel reads");
            std::cout << (span ? "Span" : "Column")
                      << (combining ? " with" : " without") << " combining, "
                      << (alternating ? "alternating" : "all")
                      << " grants: " << elapsed << " clocks for " << pixels
                      << " pixels (" << double(elapsed) / pixels
                      << " clocks/pixel)\n";
            if (!alternating && span && combining)
                check(2 * elapsed <= 3 * pixels,
                      "warm combined span exceeded 1.5 clocks per pixel");
            test.alternate_sram_grants(false);
            check(test.drain() == 0, "warm command reported an error");
        }
    }

    // Reset before the first pending store commits, with several younger
    // texel reads accepted into the warm pipeline. Also reset with that same
    // store held to exercise cancellation under output backpressure.
    for (bool held : {false, true})
    {
        test.submit({dest, 0, 0, 0, source, cmap_a});
        check(test.drain() == 0, "reset test palette warmup failed");
        const auto before_reads = test.reads();
        const auto before_writes = test.writes();
        test.submit({dest + 0x4000, 15, 0, 0, source, cmap_a});
        test.next_offer(true);
        check(test.reads() >= before_reads + 3 &&
                  test.writes() == before_writes,
              "reset checkpoint did not have several uncommitted texels");
        if (held)
        {
            for (unsigned i = 0; i < 4; ++i)
                test.idle(false);
        }
        test.reset();
        check(test.drain() == 0 && test.writes() == before_writes,
              "reset leaked a byte from the occupied pipeline");
    }
}

void queue_tests(PipelineTest &test)
{
    // Stop SRAM after the first lookup and fill all eight waiting entries.
    // Every shadow field changes while the oldest command is active.
    for (unsigned i = 0; i < 9; ++i)
    {
        test.submit({dest + i * 64, 10 + i, 0x914761ad * i, 0xf012534b - i,
                     source + i * 53, i % 2 ? cmap_a : cmap_b},
                    false);
    }
    uint32_t value = test.status(false);
    check((value & TEXEL_PIPELINE_STATUS_BUSY) != 0,
          "full queue reported idle");
    check(((value & TEXEL_PIPELINE_STATUS_QUEUE_LEVEL_MASK) >>
           TEXEL_PIPELINE_STATUS_QUEUE_LEVEL_SHIFT) == 8,
          "full queue did not report its eight waiting commands");

    const Command extra{dest + 0x1800, 4,          0xffc00000,
                        0xffc00,       source + 1, cmap_c};
    test.stage(extra, false);
    CycleInput input;
    input.mmio = Mmio{true, TEXEL_PIPELINE_REG_SPAN_GO, extra.cmap};
    input.grant = false;
    for (unsigned i = 0; i < 6; ++i)
        check(!test.cycle(input).mmio_accepted,
              "GO accepted into a full queue");
    test.send(*input.mmio);
    test.expect(extra);
    check(test.drain() == 0, "queued valid spans set STATUS error");

    // Preserve accepted writes across reset while canceling the active span
    // and a younger command that is still waiting in the queue.
    const Command interrupted{dest + 0x2000, 31,     0xff0101ab,  0x01020304,
                              source + 3,    cmap_a, Draw::column};
    test.stage(interrupted, false);
    test.write(interrupted.go_register(), interrupted.cmap, false);
    test.expect(interrupted);
    test.stage(extra, false);
    test.write(TEXEL_PIPELINE_REG_SPAN_GO, extra.cmap, false);
    test.expect(extra);
    const auto before = test.writes();
    for (unsigned i = 0; i < 1000 && test.writes() < before + 3; ++i)
        test.idle();
    check(test.writes() == before + 3,
          "could not interrupt the partially completed column");
    test.reset();
    check(test.drain() == 0, "reset left active work or an error");
}

void reset_inflight_reads(PipelineTest &test)
{
    // Admit the largest span that fits before the last SRAM page and reset
    // it before issuing any write. Reset while the texel response is
    // pending, while the cache offers its first refill, and during refill.
    const Command span{sram_base, sram_size - 257, 0,
                       0,         source,          sram_end - 255};
    for (unsigned elapsed = 0; elapsed < 3; ++elapsed)
    {
        test.stage(span, false);
        test.write(TEXEL_PIPELINE_REG_SPAN_GO, span.cmap, false);
        test.expect(span);
        test.idle(false); // Move the queued span into the sequencer.
        test.idle();      // Accept the first texel read.
        for (unsigned i = 0; i < elapsed; ++i)
            test.idle();
        test.reset();
        check(test.drain() == 0, "reset did not cancel an in-flight read");
    }
}

void access_tests(PipelineTest &test)
{
    // Each malformed bus transaction faults without producing a command.
    test.send({false, TEXEL_PIPELINE_REG_DEST, 0, 15, true});
    test.send({true, TEXEL_PIPELINE_REG_DEST + 3, 0, 15, true});
    test.send({true, TEXEL_PIPELINE_REG_SPAN_GO, cmap_a, 3, true});
    test.send({false, TEXEL_PIPELINE_REG_COLUMN_GO, cmap_a, 15, true});
    test.send({false, TEXEL_PIPELINE_REG_STATUS, 0, 12, true});
    check(test.drain() == 0 && test.accesses() == 0,
          "malformed access changed STATUS or issued SRAM requests");

    const Command invalid[] = {
        {sram_base - 1, 0, 0, 0, source, cmap_a},
        {sram_end, 1, 0, 0, source, cmap_a},
        {dest, 0, 0, 0, sram_base - 4, cmap_a},
        {dest, 0, 0, 0, sram_end - 4094, cmap_a},
        {dest, 0, 0, 0, source, sram_end + 1},
        {dest, 0, 0, 0, source, cmap_a + 1},
        {cmap_a, 0, 0, 0, source, cmap_a},
        {cmap_a - 3, 3, 0, 0, source, cmap_a},
        {dest, 0xffffffff, 0, 0, source, cmap_a},
        {0xffffffff, 0, 0, 0, source, cmap_a},
        {0xffffffff, 2, 0, 0, source, cmap_a},
        {dest, 0, 0, 0, 0xffffe000, cmap_a},
        {dest, 0, 0, 0, 0xfffff010, cmap_a},
        {sram_end - screen_width + 1, 1, 0, 0, source, cmap_a, Draw::column},
        {dest, 0, 0, 0, sram_end - 126, cmap_a, Draw::column},
        {dest, 0x40000000, 0, 0, source, cmap_a, Draw::column},
        {sram_base, 0xffffffff, 0, 0, source, cmap_b, Draw::column},
        {cmap_a, 0, 0, 0, source, cmap_a, Draw::column},
        {cmap_a - 1, 1, 0, 0, source, cmap_a, Draw::column},
        {dest, 0, 0, 0, source, cmap_a + 1, Draw::column},
    };

    auto expect_rejected = [&test](Command command)
    {
        const auto before = test.accesses();
        test.submit(command);
        check(test.drain() == TEXEL_PIPELINE_STATUS_ERROR,
              "bad span did not set sticky error");
        check(test.accesses() == before, "rejected span accessed SRAM");
        test.write(TEXEL_PIPELINE_REG_STATUS, 0xfffeff);
        check(test.status() == TEXEL_PIPELINE_STATUS_ERROR,
              "reserved bits cleared sticky error");
        test.write(TEXEL_PIPELINE_REG_STATUS, TEXEL_PIPELINE_STATUS_ERROR);
        check(test.status() == 0,
              "write-one-to-clear did not clear sticky error");
        test.submit({dest, 1, 0xffffffff, 0x04000c00, source + 3, cmap_b});
        check(test.drain() == 0, "valid span failed after an error");
    };
    for (Command command : invalid)
        expect_rejected(command);

    // Exercise carries into every high bit of the widened column endpoint.
    for (unsigned bit = 33; bit <= 40; ++bit)
    {
        const auto count = uint32_t((uint64_t{1} << bit) / screen_width + 1);
        expect_rejected({dest, count, 0, 0, source, cmap_a, Draw::column});
    }

    test.submit(invalid[0]);
    test.submit({dest + 3, 0, 1, 0, source, cmap_c});
    check(test.drain() == TEXEL_PIPELINE_STATUS_ERROR,
          "valid span cleared a previous error");
    test.reset();
    check(test.status() == 0, "reset did not clear sticky error");
}
constexpr uint32_t palettes[] = {cmap_a, cmap_b, cmap_c, cmap_d};

Command random_command(std::mt19937 &random)
{
    Command command{};
    do
    {
        command.draw = (random() & 1) ? Draw::span : Draw::column;
        const unsigned stride = command.draw == Draw::span ? 1 : screen_width;
        const unsigned texels = command.draw == Draw::span ? 4096 : 128;
        const unsigned max_count = command.draw == Draw::span ? 319 : 199;
        command.count = (random() & 127) == 0 ? max_count : random() % 8;
        command.dest =
            sram_base + random() % (sram_size - command.count * stride);
        command.source = sram_base + random() % (sram_size - texels + 1);
        command.cmap = palettes[random() % std::size(palettes)];
        command.pos = random();
        command.step = random();
    } while (!valid(command));
    return command;
}

void random_tests(PipelineTest &test)
{
    constexpr uint32_t seeds[] = {0x93502acf, 0xf08ac357, 0x1654de21,
                                  0x6d27e154};
    constexpr unsigned per_seed = 50000;
    uint64_t drained_total = 0, accepted_total = 0, invalid_total = 0,
             canceled_total = 0;
    for (uint32_t seed : seeds)
    {
        std::cout << "Texel seed 0x" << std::hex << seed << std::dec
                  << std::endl;
        test.reset();
        test.seed_memory(seed);
        test.randomize_grants(seed ^ 0xfff162ac);
        std::mt19937 random(seed ^ 0x616e8deb);
        const auto stalls_before = test.stalled_cycles();
        unsigned drained = 0, accepted = 0, invalid = 0, canceled = 0;
        unsigned resets = 0, edits = 0;
        uint64_t retained_pixels = 0;
        while (drained < per_seed)
        {
            // A batch starts with drained SRAM, so CPU palette writes have
            // a defined order relative to every command in this batch.
            if ((random() & 3) == 0)
            {
                const uint32_t base = palettes[random() % std::size(palettes)];
                const uint32_t offset = 4 * (random() % 64);
                const uint32_t data = random();
                const unsigned mask = 1 + random() % 15;
                test.cpu_edit(base + offset, data, mask);
                ++edits;
            }
            const unsigned batch =
                std::min(2u + unsigned(random() % 7), per_seed - drained);
            for (unsigned i = 0; i < batch; ++i)
                test.submit(random_command(random));
            accepted += batch;
            drained += batch;

            const bool reject_overlap = (random() & 31) == 0;
            if (reject_overlap)
            {
                auto overlap = random_command(random);
                overlap.dest = overlap.cmap + random() % 256;
                overlap.count = random() % 8;
                check(!valid(overlap), "random overlap case was not invalid");
                test.submit(overlap);
                ++invalid;
            }
            check(test.drain() ==
                      (reject_overlap ? TEXEL_PIPELINE_STATUS_ERROR : 0),
                  "random command batch reported wrong sticky error");
            if (reject_overlap)
                test.write(TEXEL_PIPELINE_REG_STATUS,
                           TEXEL_PIPELINE_STATUS_ERROR);

            if ((random() & 31) == 0)
            {
                const auto writes_before = test.writes();
                const unsigned queued = 3 + random() % 5;
                for (unsigned i = 0; i < queued; ++i)
                    test.submit(random_command(random), false);
                accepted += queued;
                const unsigned clocks = random() % 640;
                for (unsigned i = 0; i < clocks; ++i)
                    test.idle();
                canceled += test.remaining_commands();
                retained_pixels += test.writes() - writes_before;
                ++resets;
                test.reset();
                check(test.drain() == 0, "random reset left outstanding work");
            }
        }
        const auto stalls = test.stalled_cycles() - stalls_before;
        check(canceled && retained_pixels && invalid && edits && stalls,
              "random run missed a reset, edit, rejection, or SRAM stall");
        std::cout << "  " << accepted << " valid accepted, "
                  << (accepted - canceled) << " completed (" << drained
                  << " through normal drains), " << invalid
                  << " rejected overlaps, " << canceled << " canceled by "
                  << resets << " resets, " << retained_pixels
                  << " pixels retained across reset, " << edits
                  << " CPU edits, " << stalls << " SRAM stalls\n";
        drained_total += drained;
        accepted_total += accepted;
        invalid_total += invalid;
        canceled_total += canceled;
    }
    std::cout << "Texel totals: " << accepted_total << " valid accepted, "
              << (accepted_total - canceled_total) << " completed, "
              << drained_total << " through normal drains, " << invalid_total
              << " rejected overlaps, " << canceled_total
              << " reset cancellations\n";
}

} // namespace

int main(int argc, char **argv)
{
    check(argc == 3, "expected test name and coverage path");
    PipelineTest test;
    const std::string_view mode = argv[1];
    if (mode == "span")
        span_tests(test);
    else if (mode == "column")
        column_tests(test);
    else if (mode == "queue")
    {
        queue_tests(test);
        reset_inflight_reads(test);
    }
    else if (mode == "access")
        access_tests(test);
    else if (mode == "stores")
    {
        store_tests(test);
        buffered_pixel_tests(test);
    }
    else if (mode == "alias")
        alias_tests(test);
    else if (mode == "throughput")
        throughput_tests(test);
    else if (mode == "random")
        random_tests(test);
    else
        check(false, "unknown texel pipeline test");
    test.write_coverage(argv[2]);
}
