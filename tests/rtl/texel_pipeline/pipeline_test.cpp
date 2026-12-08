#include "../peripheral_test.h"
#include "Vtexel_pipeline.h"
#include "texel_pipeline_regs.h"
#include "verilated_cov.h"
#include <cstdint>
#include <optional>
#include <random>
#include <vector>

namespace
{
constexpr uint32_t sram_base = 0x10000000;
constexpr uint32_t sram_size = 0x80000;
constexpr uint32_t sram_end = sram_base + sram_size - 1;
constexpr uint32_t source = sram_base + 0xc018;
constexpr uint32_t cmap_a = sram_base + 0x1200;
constexpr uint32_t cmap_b = sram_base + 0x23500;
constexpr uint32_t cmap_c = sram_base + 0x6da00;
constexpr uint32_t cmap_d = sram_base + 0x10500;
constexpr uint32_t dest = sram_base + 0x403a0;

struct Span
{
    uint32_t dest, count, pos, step, source, cmap;
};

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
        std::mt19937 random(37337);
        for (auto &byte : actual)
            byte = random() & 255;
        expected = actual;
        reset();
    }

    CycleResult cycle(const CycleInput &input = {})
    {
        dut.clk = 0;
        dut.reset = input.reset;
        dut.mmio_req_valid = input.mmio.has_value();
        if (input.mmio)
        {
            dut.mmio_req_write = input.mmio->write;
            dut.mmio_req_addr = input.mmio->addr;
            dut.mmio_req_data = input.mmio->data;
            dut.mmio_req_mask = input.mmio->mask;
        }
        dut.sram_req_ready = input.grant && !input.cpu_write;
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
        if (pending_read)
            check(!request || request->write,
                  "read response supplied same-cycle credit");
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
        pending_read = accepted_sram && !request->write;
        if (accepted_sram)
        {
            check((request->addr & 3) == 0 && request->mask &&
                      in_sram(request->addr) &&
                      in_sram(uint64_t{request->addr} + 3),
                  "engine SRAM request outside the aligned access contract");
            ++engine_accesses;
            if (request->write)
                engine_writes += store(actual, *request);
            else
            {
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
        return result;
    }

    void reset()
    {
        CycleInput input;
        input.reset = true;
        cycle(input);
        cycle();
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

    void stage(Span span, bool grant = true)
    {
        write(TEXEL_PIPELINE_REG_DEST, span.dest, grant);
        write(TEXEL_PIPELINE_REG_COUNT, span.count, grant);
        write(TEXEL_PIPELINE_REG_POS, span.pos, grant);
        write(TEXEL_PIPELINE_REG_STEP, span.step, grant);
        write(TEXEL_PIPELINE_REG_SOURCE, span.source, grant);
    }

    void submit(Span span, bool grant = true)
    {
        stage(span, grant);
        write(TEXEL_PIPELINE_REG_SPAN_GO, span.cmap, grant);
        model(span);
    }

    void model(Span span)
    {
        if (!valid(span))
            return;

        // DoomGeneric's R_DrawSpan loop, using unsigned 32-bit positions.
        do
        {
            const auto index = ((span.pos >> 4) & 0x0fc0) | (span.pos >> 26);
            const auto texel = expected.at(span.source - sram_base + index);
            expected.at(span.dest - sram_base) =
                expected.at(span.cmap - sram_base + texel);
            ++span.dest;
            span.pos += span.step;
            ++expected_writes;
        } while (span.count--);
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
        for (size_t i = 0; i < actual.size(); ++i)
        {
            if (actual[i] == expected[i])
                continue;
            std::cerr << "SRAM mismatch at " << std::hex << (sram_base + i)
                      << std::dec << ", expected " << unsigned(expected[i])
                      << ", got " << unsigned(actual[i]) << '\n';
            check(false, "SRAM differs from the R_DrawSpan reference");
        }
    }

    void cpu_edit(uint32_t addr, uint32_t data, unsigned mask)
    {
        CycleInput input;
        input.cpu_write = MemoryRequest{true, addr, data, mask};
        cycle(input);
    }

    unsigned accesses() const
    {
        return engine_accesses;
    }
    unsigned writes() const
    {
        return engine_writes;
    }

    void write_coverage(const char *path)
    {
        context.coveragep()->write(path);
    }

  private:
    static bool in_sram(uint64_t address)
    {
        return address >= sram_base && address <= sram_end;
    }

    static bool valid(Span span)
    {
        const uint64_t last_pixel = uint64_t{span.dest} + span.count;
        const uint64_t last_texture = uint64_t{span.source} + 4095;
        const uint64_t last_cmap = uint64_t{span.cmap} + 255;
        return in_sram(span.dest) && in_sram(last_pixel) &&
               in_sram(span.source) && in_sram(last_texture) &&
               in_sram(span.cmap) && in_sram(last_cmap) &&
               (span.cmap % 256) == 0 &&
               (last_pixel < span.cmap || last_cmap < span.dest);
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
    std::optional<MemoryRequest> held_sram;
    std::optional<bool> pending_mmio_fault;
    bool pending_sram = false, pending_read = false;
    uint32_t read_data = 0;
    unsigned engine_accesses = 0, engine_writes = 0, expected_writes = 0;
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
    Span span{dest + 0xd00, 15, 0xfff00101, 0x2001c020, source, cmap_a};
    test.stage(span);
    test.write(TEXEL_PIPELINE_REG_SPAN_GO, span.cmap);
    test.model(span);
    span.cmap = cmap_b;
    test.write(TEXEL_PIPELINE_REG_SPAN_GO, span.cmap);
    test.model(span);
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

    const Span extra{dest + 0x1800, 4, 0xffc00000, 0xffc00, source + 1, cmap_c};
    test.stage(extra, false);
    CycleInput input;
    input.mmio = Mmio{true, TEXEL_PIPELINE_REG_SPAN_GO, extra.cmap};
    input.grant = false;
    for (unsigned i = 0; i < 6; ++i)
        check(!test.cycle(input).mmio_accepted,
              "GO accepted into a full queue");
    test.send(*input.mmio);
    test.model(extra);
    check(test.drain() == 0, "queued valid spans set STATUS error");

    // Preserve accepted writes across reset while canceling the active span
    // and a younger command that is still waiting in the queue.
    Span interrupted{dest + 0x2000, 31,         0xff0101ab,
                     0x01020304,    source + 3, cmap_a};
    test.stage(interrupted, false);
    test.write(TEXEL_PIPELINE_REG_SPAN_GO, interrupted.cmap, false);
    test.stage(extra, false);
    test.write(TEXEL_PIPELINE_REG_SPAN_GO, extra.cmap, false);
    const auto before = test.writes();
    for (unsigned i = 0; i < 1000 && test.writes() < before + 3; ++i)
        test.idle();
    check(test.writes() == before + 3,
          "could not interrupt the partially completed span");
    interrupted.count = 2;
    test.model(interrupted);
    test.reset();
    check(test.drain() == 0, "reset left active work or an error");
}

void reset_inflight_reads(PipelineTest &test)
{
    // Admit the largest span that fits before the last SRAM page and reset
    // it before issuing any write. Reset separately at the texel response,
    // map request, and map response phases.
    const Span span{sram_base, sram_size - 257, 0, 0, source, sram_end - 255};
    for (unsigned elapsed = 0; elapsed < 3; ++elapsed)
    {
        test.stage(span, false);
        test.write(TEXEL_PIPELINE_REG_SPAN_GO, span.cmap, false);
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
    test.send({true, TEXEL_PIPELINE_REG_COLUMN_GO, cmap_a, 15, true});
    test.send({false, TEXEL_PIPELINE_REG_STATUS, 0, 12, true});
    check(test.drain() == 0 && test.accesses() == 0,
          "malformed access changed STATUS or issued SRAM requests");

    const Span invalid[] = {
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
    };

    for (Span span : invalid)
    {
        const auto before = test.accesses();
        test.submit(span);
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
    }

    test.submit(invalid[0]);
    test.submit({dest + 3, 0, 1, 0, source, cmap_c});
    check(test.drain() == TEXEL_PIPELINE_STATUS_ERROR,
          "valid span cleared a previous error");
    test.reset();
    check(test.status() == 0, "reset did not clear sticky error");
}
} // namespace

int main(int argc, char **argv)
{
    check(argc == 3, "expected test name and coverage path");
    PipelineTest test;
    const std::string_view mode = argv[1];
    if (mode == "span")
        span_tests(test);
    else if (mode == "queue")
    {
        queue_tests(test);
        reset_inflight_reads(test);
    }
    else if (mode == "access")
        access_tests(test);
    else
        check(false, "unknown texel pipeline test");
    test.write_coverage(argv[2]);
}
