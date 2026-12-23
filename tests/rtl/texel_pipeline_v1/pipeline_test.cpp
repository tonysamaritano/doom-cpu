#include "../peripheral_test.h"
#include "Vtexel_pipeline_v1.h"
#include "Vtexel_pipeline_v1___024root.h"
#include "texel_pipeline_v1_regs.h"
#include "verilated_cov.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <deque>
#include <iomanip>
#include <optional>
#include <random>
#include <vector>

namespace
{

constexpr uint32_t ram_base = 0x10000000;
constexpr uint32_t ram_size = 0x80000;
constexpr uint32_t ram_end = ram_base + ram_size;
constexpr uint32_t stride = 320;
constexpr uint32_t height = 200;

constexpr unsigned status = TEXEL_PIPELINE_V1_REG_STATUS;
constexpr unsigned busy_bit = TEXEL_PIPELINE_V1_STATUS_BUSY;
constexpr unsigned error_bit = TEXEL_PIPELINE_V1_STATUS_ERROR;
constexpr unsigned level_mask = TEXEL_PIPELINE_V1_STATUS_QUEUE_LEVEL_MASK;

struct Pixel
{
    uint32_t dest, source, cmap;
};

struct Draw
{
    bool column;
    uint32_t dest, count, pos, step, source, cmap;
};

struct Mmio
{
    unsigned offset;
    uint32_t data = 0;
    bool write = true;
    unsigned mask = 15;
    bool fault = false;
};

struct Request
{
    uint32_t addr, data;
    unsigned mask;
    bool write;

    bool operator==(const Request &other) const
    {
        return addr == other.addr && write == other.write &&
               mask == other.mask && (!write || data == other.data);
    }
};

struct Edge
{
    bool mmio_accepted;
    std::optional<uint32_t> mmio_reply;
    std::optional<Request> sram;
};

class Test
{
  public:
    explicit Test(bool write_acks)
        : acknowledge_writes(write_acks), dut(&context), memory(ram_size),
          reference(ram_size)
    {
        std::mt19937 random(0x7e1e11);
        for (auto &byte : memory)
            byte = random() & 255;
        reference = memory;
        reset();
    }

    Edge cycle(std::optional<Mmio> mmio = {}, bool grant = true,
               bool resetting = false, std::optional<Request> external = {})
    {
        dut.clk = 0;
        dut.reset = resetting;
        dut.mmio_req_valid = mmio.has_value();
        if (mmio)
        {
            dut.mmio_req_addr = mmio->offset;
            dut.mmio_req_data = mmio->data;
            dut.mmio_req_write = mmio->write;
            dut.mmio_req_mask = mmio->mask;
        }
        const bool available =
            grant && !external && (!grants || ((*grants)() & 7) < 5);
        dut.sram_req_ready = available;
        dut.sram_rsp_valid = pending_sram.has_value() && !resetting;
        dut.sram_rsp_data = pending_sram.value_or(0xab1ed568);
        dut.sram_snoop_valid = 0;
        // The nontransfer payload must have no effect, including its
        // address bits above the physical SRAM window.
        dut.sram_snoop_base = edges & 1 ? 0xffffff : 0;
        dut.sram_snoop_mask = 0;
        dut.eval();

        const auto request = offer();
        if (!resetting && held)
            check(request == held, "SRAM offer changed while stalled");
        const bool accepted_sram = request && available;
        auto snoop = external;
        if (accepted_sram && request->write)
            snoop = request;
        if (snoop && !resetting)
        {
            dut.sram_snoop_valid = 1;
            dut.sram_snoop_base = snoop->addr >> 8;
            dut.sram_snoop_mask = snoop->mask;
        }
        dut.eval();
        check(offer() == request, "write snoop changed the current SRAM offer");

        const bool mmio_ready = dut.mmio_req_ready;
        const auto read_valid = dut.sram_rsp_valid;
        const auto read_data = dut.sram_rsp_data;
        dut.sram_rsp_valid = !read_valid;
        dut.sram_rsp_data = ~read_data;
        dut.eval();
        check(offer() == request && dut.mmio_req_ready == mmio_ready,
              "current SRAM response changed a request");
        dut.sram_rsp_valid = read_valid;
        dut.sram_rsp_data = read_data;
        dut.eval();

        if (resetting)
            check(!request && !dut.mmio_req_ready && !dut.mmio_rsp_valid,
                  "a transfer escaped shared reset");
        else
        {
            if (!pixels.empty())
                check(dut.sim_busy,
                      "busy cleared before the final expected pixel");
            if (dut.sim_setup_busy && dut.sim_pixel_busy)
                ++overlap_edges;
            if (mmio)
                check(bool(dut.mmio_req_can_fault) == mmio->fault,
                      "wrong combinational MMIO fault classification");
        }

        Edge result{bool(mmio && mmio_ready), {}, request};
        check(bool(dut.mmio_rsp_valid) ==
                  (!resetting && pending_mmio_fault.has_value()),
              "accepted MMIO did not return one reply on the next cycle");
        if (dut.mmio_rsp_valid)
        {
            check(bool(dut.mmio_rsp_fault) == *pending_mmio_fault,
                  "wrong MMIO reply fault classification");
            result.mmio_reply = dut.mmio_rsp_data;
        }
        pending_mmio_fault =
            result.mmio_accepted ? std::optional(mmio->fault) : std::nullopt;
        pending_sram.reset();
        held = !available ? request : std::nullopt;
        if (held)
            ++stalls;
        if (accepted_sram)
        {
            check(request->addr >= ram_base && request->addr < ram_end &&
                      (request->addr & 3) == 0 && request->mask != 0,
                  "SRAM access violated its address or lane contract");
            if (request->write)
            {
                verify_write(*request);
                ++stores;
                if (acknowledge_writes)
                    pending_sram = 0xab1ed568;
            }
            else
            {
                ++reads;
                // Unselected bytes have no defined value on the SRAM bus.
                uint32_t reply = 0x78a501de;
                for (unsigned lane = 0; lane < 4; ++lane)
                {
                    if ((request->mask >> lane) & 1)
                    {
                        const auto mask = 255u << (8 * lane);
                        const auto byte =
                            memory.at(request->addr + lane - ram_base);
                        reply =
                            (reply & ~mask) | (uint32_t{byte} << (8 * lane));
                    }
                }
                pending_sram = reply;
            }
        }
        if (external && !resetting)
        {
            check(external->write,
                  "external SRAM access must be a masked write");
            for (unsigned lane = 0; lane < 4; ++lane)
                if ((external->mask >> lane) & 1)
                    poke(external->addr + lane, external->data >> (8 * lane));
        }

        dut.clk = 1;
        dut.eval();
        ++edges;
        return result;
    }

    void reset()
    {
        cycle({}, false, true);
        pixels.clear();
        cycle();
        check(!dut.sim_busy, "busy survived shared reset");
        check(memory == reference, "reset changed a committed SRAM byte");
    }

    void send(Mmio mmio, bool grant = true)
    {
        for (unsigned i = 0; i < 1000000; ++i)
        {
            if (cycle(mmio, grant).mmio_accepted)
                return;
            ++mmio_waits;
        }
        check(false, "MMIO offer was never accepted");
    }

    void write(unsigned offset, uint32_t data, bool grant = true)
    {
        send({offset, data}, grant);
    }

    uint32_t read_status(bool grant = true)
    {
        send({status, 0, false}, grant);
        const auto value = cycle({}, grant).mmio_reply.value();
        check((value & ~(busy_bit | level_mask | error_bit)) == 0,
              "STATUS returned reserved bits");
        return value;
    }

    void drain(bool expect_error = false)
    {
        for (unsigned i = 0; i < 2000000 && dut.sim_busy; ++i)
            cycle();
        check(!dut.sim_busy, "TP1 did not drain with SRAM grants available");
        const auto value = read_status();
        check(value == (expect_error ? error_bit : 0),
              "STATUS did not report the drained queue and expected error");
        check(pixels.empty(), "expected SRAM pixels remained after drain");
        check(memory == reference, "SRAM image diverged");
    }

    void expect(Draw draw)
    {
        for (uint32_t i = 0; i <= draw.count; ++i)
        {
            const auto index =
                draw.column ? (draw.pos >> 16) & 127
                            : 64 * ((draw.pos >> 10) & 63) + (draw.pos >> 26);
            pixels.push_back({draw.dest, draw.source + index, draw.cmap});
            draw.pos += draw.step;
            draw.dest += draw.column ? stride : 1;
        }
    }

    void stage(Draw draw, bool grant = true)
    {
        write(TEXEL_PIPELINE_V1_REG_DEST, draw.dest, grant);
        write(TEXEL_PIPELINE_V1_REG_COUNT, draw.count, grant);
        write(TEXEL_PIPELINE_V1_REG_POS, draw.pos, grant);
        write(TEXEL_PIPELINE_V1_REG_STEP, draw.step, grant);
        write(TEXEL_PIPELINE_V1_REG_SOURCE, draw.source, grant);
    }

    void submit(Draw draw, bool legal = true, bool grant = true)
    {
        stage(draw, grant);
        write(go_offset(draw), draw.cmap, grant);
        if (legal)
            expect(draw);
    }

    static unsigned go_offset(Draw draw)
    {
        return draw.column ? TEXEL_PIPELINE_V1_REG_COLUMN_GO
                           : TEXEL_PIPELINE_V1_REG_SPAN_GO;
    }

    void poke(uint32_t addr, uint8_t value)
    {
        memory.at(addr - ram_base) = value;
        reference.at(addr - ram_base) = value;
    }

    void word(uint32_t addr, uint32_t value)
    {
        for (unsigned lane = 0; lane < 4; ++lane)
            poke(addr + lane, value >> (8 * lane));
    }

    template <typename Words> void words(uint32_t addr, const Words &values)
    {
        for (auto value : values)
        {
            word(addr, value);
            addr += 4;
        }
    }

    void random_grants(uint32_t seed)
    {
        grants.emplace(seed);
    }

    void hold_next_store()
    {
        for (unsigned i = 0; i < 1000; ++i)
        {
            const auto request = cycle({}, false).sram;
            if (request && request->write)
                return;
            if (request)
                cycle();
        }
        check(false, "did not reach a backpressured store");
    }

    unsigned setup_state() const
    {
        return dut.rootp->texel_pipeline_v1__DOT__setup__DOT__state;
    }

    size_t remaining() const
    {
        return pixels.size();
    }

    std::optional<std::mt19937> grants;
    unsigned edges = 0, reads = 0, stores = 0, stalls = 0, mmio_waits = 0;
    unsigned overlap_edges = 0, written_pixels = 0;

    void finish(const char *path)
    {
        std::cout << edges << " clocks, " << reads << " SRAM reads, " << stores
                  << " SRAM stores, " << written_pixels << " checked pixels, "
                  << stalls << " stalled SRAM offers, " << mmio_waits
                  << " stalled MMIO clocks, " << overlap_edges
                  << " overlapping setup/pixel clocks\n";
        context.coveragep()->write(path);
    }

  private:
    std::optional<Request> offer() const
    {
        if (!dut.sram_req_valid)
            return std::nullopt;
        return Request{dut.sram_req_addr, dut.sram_req_data, dut.sram_req_mask,
                       bool(dut.sram_req_write)};
    }

    void verify_write(Request request)
    {
        for (unsigned lane = 0; lane < 4; ++lane)
        {
            if (((request.mask >> lane) & 1) == 0)
                continue;
            const auto addr = request.addr + lane;
            check(!pixels.empty(), "unexpected SRAM pixel write");
            const auto pixel = pixels.front();
            pixels.pop_front();
            const auto texel = reference.at(pixel.source - ram_base);
            const auto value = static_cast<uint8_t>(request.data >> (8 * lane));
            const auto expected = reference.at(pixel.cmap + texel - ram_base);
            if (addr != pixel.dest || value != expected)
            {
                std::cerr << "edge " << edges << std::hex << " SRAM byte at "
                          << addr << " = " << unsigned(value) << ", expected "
                          << pixel.dest << " = " << unsigned(expected)
                          << " using source " << pixel.source << " and map "
                          << pixel.cmap << '\n';
                check(false, "pixel value or painter order mismatch");
            }
            ++written_pixels;
            memory.at(addr - ram_base) = value;
            reference.at(pixel.dest - ram_base) = expected;
        }
    }

    const bool acknowledge_writes;
    VerilatedContext context;
    Vtexel_pipeline_v1 dut;
    std::vector<uint8_t> memory, reference;
    std::deque<Pixel> pixels;
    std::optional<Request> held;
    std::optional<bool> pending_mmio_fault;
    std::optional<uint32_t> pending_sram;
};

constexpr uint32_t framebuffer = ram_base;
constexpr uint32_t flat = ram_base + 0x11000;
constexpr uint32_t texture = ram_base + 0x12300;
constexpr uint32_t plane_address = ram_base + 0x14000;
constexpr uint32_t tops = ram_base + 0x14103;
constexpr uint32_t bottoms = ram_base + 0x14301;
constexpr uint32_t slopes = ram_base + 0x14500;
constexpr uint32_t distances = ram_base + 0x14900;
constexpr uint32_t angles = ram_base + 0x14e00;
constexpr uint32_t sine = ram_base + 0x16000;
constexpr uint32_t tangent = ram_base + 0x20000;
constexpr uint32_t plane_lights = ram_base + 0x24000;
constexpr uint32_t wall_lights = ram_base + 0x24200;
constexpr uint32_t directory = ram_base + 0x24500;
constexpr uint32_t maps = ram_base + 0x25000;

constexpr unsigned plane_go = TEXEL_PIPELINE_V1_REG_PLANE_GO;
constexpr unsigned wall_begin = TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_BEGIN;
constexpr unsigned wall_data = TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_DATA;
constexpr unsigned wall_geometry = TEXEL_PIPELINE_V1_REG_WALL_GEOMETRY;
constexpr unsigned wall_scale = TEXEL_PIPELINE_V1_REG_WALL_SCALE;
constexpr unsigned wall_go = TEXEL_PIPELINE_V1_REG_WALL_GO;
constexpr unsigned control = TEXEL_PIPELINE_V1_REG_CONTROL;

int64_t signed_word(uint32_t value)
{
    return value < 0x80000000 ? value : int64_t{value} - 0x100000000;
}

int64_t arithmetic_shift(int64_t value, unsigned bits)
{
    const auto divisor = int64_t{1} << bits;
    return (value - (value < 0 ? divisor - 1 : 0)) / divisor;
}

uint32_t fixed_mul(uint32_t a, uint32_t b)
{
    return arithmetic_shift(signed_word(a) * signed_word(b), 16);
}

uint32_t pack_uv(uint32_t x, uint32_t y)
{
    return ((x << 10) & 0xffff0000) | ((y >> 6) & 0xffff);
}

struct Tables
{
    std::array<uint32_t, height> slope;
    std::array<uint32_t, stride> distance, angle;
    std::array<uint32_t, 10240> sin;
    std::array<uint32_t, 4096> tan;
    std::array<uint32_t, 128> plane_light;
    std::array<uint32_t, 48> wall_light;
    std::array<uint32_t, 8> columns;

    explicit Tables(Test &test)
    {
        std::mt19937 random(0x50a73711);
        for (auto &value : slope)
            value = 5000 + (random() % 300000);
        for (auto &value : distance)
            value = 65536 + (random() % 60000);
        for (auto &value : angle)
            value = random();
        for (auto &value : sin)
            value = random() % 131073 - 65536u;
        for (auto &value : tan)
            value = random() % 8388609 - 4194304u;
        for (unsigned i = 0; i < plane_light.size(); ++i)
            plane_light[i] = maps + 256 * (i % 7);
        for (unsigned i = 0; i < wall_light.size(); ++i)
            wall_light[i] = maps + 256 * (i % 7);
        for (unsigned i = 0; i < columns.size(); ++i)
            columns[i] = texture + 131 * i;

        test.words(slopes, slope);
        test.words(distances, distance);
        test.words(angles, angle);
        test.words(sine, sin);
        test.words(tangent, tan);
        test.words(plane_lights, plane_light);
        test.words(wall_lights, wall_light);
        test.words(directory, columns);
    }
};

struct Bounds
{
    uint8_t top = 255, bottom = 0;

    bool includes(unsigned y) const
    {
        return top <= y && y <= bottom;
    }
};

struct Plane
{
    unsigned first = 0, last = 319;
    uint32_t altitude = 10u << 16;
    uint32_t viewx = 0x89abc123, viewy = 0x7fff1034, viewangle = 0xfff98000;
    uint32_t xscale = 0xfff9f041, yscale = 0x000310ca;
    uint32_t fixed_colormap = 0;
    uint32_t source = flat;
    std::array<Bounds, stride> bounds{};

    void publish(Test &test, uint32_t descriptor = plane_address,
                 uint32_t top_buffer = tops,
                 uint32_t bottom_buffer = bottoms) const
    {
        test.words(descriptor,
                   std::array<uint32_t, 16>{
                       framebuffer, source, top_buffer, bottom_buffer,
                       first | (last << 9), altitude, viewx, viewy, viewangle,
                       xscale, yscale, slopes, distances, angles, sine,
                       fixed_colormap ? fixed_colormap | 1 : plane_lights});
        for (auto x = first; x <= last; ++x)
        {
            test.poke(top_buffer + x, bounds[x].top);
            test.poke(bottom_buffer + x, bounds[x].bottom);
        }
    }
};

class PlaneOracle
{
  public:
    void clear()
    {
        for (auto &row : cache)
            row.key = 0;
    }

    void expect(Test &test, const Tables &table, const Plane &plane)
    {
        std::array<std::optional<unsigned>, height> runs;
        for (unsigned x = plane.first; x <= plane.last + 1; ++x)
        {
            const auto bound = x <= plane.last ? plane.bounds[x] : Bounds{};
            // The upper closures emit high-to-low on screen. Remaining
            // closures emit from the bottom of the frame upward.
            const unsigned split = std::min<unsigned>(bound.top, height);
            for (unsigned y = 0; y < split; ++y)
                close_run(test, table, plane, runs[y], bound, y, x);
            for (unsigned y = height; y > split; --y)
                close_run(test, table, plane, runs[y - 1], bound, y - 1, x);
            for (unsigned y = 0; y < height; ++y)
                if (bound.includes(y) && !runs[y])
                    runs[y] = x;
        }
    }

  private:
    struct Row
    {
        uint32_t key = 0, distance = 0, dx = 0, dy = 0;
    };

    void close_run(Test &test, const Tables &table, const Plane &plane,
                   std::optional<unsigned> &start, Bounds bound, unsigned y,
                   unsigned x)
    {
        if (!start || bound.includes(y))
            return;
        auto &row = cache[y];
        if (row.key != plane.altitude)
        {
            row.key = plane.altitude;
            row.distance = fixed_mul(plane.altitude, table.slope[y]);
            row.dx = fixed_mul(row.distance, plane.xscale);
            row.dy = fixed_mul(row.distance, plane.yscale);
        }
        const auto length = fixed_mul(row.distance, table.distance[*start]);
        const auto angle = (plane.viewangle + table.angle[*start]) >> 19;
        const auto u = plane.viewx + fixed_mul(table.sin[angle + 2048], length);
        const auto v = 0u - plane.viewy - fixed_mul(table.sin[angle], length);
        const auto light = std::min<uint32_t>(
            arithmetic_shift(signed_word(row.distance), 20), 127);
        const auto cmap = plane.fixed_colormap ? plane.fixed_colormap
                                               : table.plane_light[light];
        test.expect({false, framebuffer + y * stride + *start, x - *start - 1,
                     pack_uv(u, v), pack_uv(row.dx, row.dy), plane.source,
                     cmap});
        start.reset();
    }

    std::array<Row, height> cache{};
};

struct WallContext
{
    uint32_t center = 100, offset = 0x00ff9fa2, distance = 0x0053aa12;
    uint32_t center_angle = 0x30001000;
    std::array<uint32_t, 3> mid{0x0061f175, 0xfffe127a, 0x80000123};

    void publish(Test &test, bool grant = true) const
    {
        test.write(wall_begin, 0, grant);
        write_data(test, grant);
    }

    void write_data(Test &test, bool grant = true) const
    {
        for (const auto value :
             {framebuffer, center, angles, tangent, offset, distance,
              center_angle, wall_lights, mid[0], mid[1], mid[2]})
            test.write(wall_data, value, grant);
    }
};

struct Wall
{
    unsigned x, low, high, tier;
    uint32_t scale,
        source; // An absolute pointer directory when its width is given.
    unsigned directory_log2 = 0;
    bool resident = false;

    unsigned geometry() const
    {
        return x | (low << 9) | (high << 17) | (tier << 25) |
               (uint32_t{resident} << 27) | (directory_log2 << 28);
    }

    void submit(Test &test, bool grant = true) const
    {
        test.write(wall_geometry, geometry(), grant);
        test.write(wall_scale, scale, grant);
        test.write(wall_go, source, grant);
    }

    void expect(Test &test, const Tables &table,
                const WallContext &context) const
    {
        const auto light = std::min(scale / 4096, 47u);
        const auto step = UINT32_MAX / scale;
        const auto pos =
            context.mid.at(tier - 1) + (uint32_t{low} - context.center) * step;
        auto tex = source;
        if (resident)
        {
            const auto angle = (context.center_angle + table.angle[x]) >> 19;
            check(angle < table.tan.size(), "invalid test tangent angle");
            const auto raw =
                context.offset - fixed_mul(table.tan[angle], context.distance);
            const auto column = arithmetic_shift(signed_word(raw), 16);
            tex = table.columns.at(uint32_t(column) &
                                   ((1u << directory_log2) - 1));
        }
        test.expect({true, framebuffer + low * stride + x, high - low, pos,
                     step, tex, table.wall_light[light]});
    }
};

void mmio(Test &test)
{
    check(test.read_status() == 0, "STATUS is not clear after reset");
    for (unsigned addr = 0; addr < 64; ++addr)
    {
        if (addr != status)
            test.send({addr, 0, false, 15, true});
        if ((addr & 3) != 0 || addr == 0x3c)
            test.send({addr, 0, true, 15, true});
        for (unsigned mask = 0; mask < 15; ++mask)
        {
            test.send({addr, 0, false, mask, true});
            test.send({addr, UINT32_MAX, true, mask, true});
        }
    }
    check(test.read_status() == 0 && test.reads == 0 && test.stores == 0,
          "faulting MMIO mutated TP1");

    test.write(wall_data, 0);
    test.drain(true);
    test.write(status, error_bit);
    WallContext{}.publish(test);
    test.write(wall_data, 0);
    test.drain(true);
    test.reset();

    const Draw single{false, framebuffer + 3, 0, 0xffffffff, 0x41, flat, maps};
    auto invalid = single;
    invalid.dest = ram_end;
    test.submit(invalid, false);
    test.drain(true);
    invalid.dest = ram_base - 1;
    test.submit(invalid, false);
    invalid.dest = ram_end - 1;
    invalid.count = 1;
    test.submit(invalid, false);
    invalid.dest = framebuffer;
    invalid.count = UINT32_MAX;
    test.submit(invalid, false);
    invalid = single;
    invalid.source = ram_end - 4095;
    test.submit(invalid, false);
    invalid.source = 0xfffffffcu;
    test.submit(invalid, false);
    invalid = single;
    invalid.cmap = maps + 1;
    test.submit(invalid, false);
    invalid.cmap = ram_end;
    test.submit(invalid, false);
    invalid.cmap = maps;
    invalid.dest = maps + 255;
    test.submit(invalid, false);
    test.drain(true);
    check(test.reads == 0 && test.stores == 0,
          "illegal legacy GO touched SRAM");

    test.write(status, UINT32_MAX ^ error_bit);
    check(test.read_status() == error_bit, "write zero cleared sticky error");
    test.submit(single);
    test.drain(true);
    test.write(status, error_bit);
    test.drain();

    auto boundary = single;
    boundary.source = ram_end - 4096;
    boundary.cmap = ram_end - 256;
    boundary.dest = framebuffer;
    test.submit(boundary);
    boundary.column = true;
    boundary.dest = ram_end - stride - 1;
    boundary.cmap = maps;
    boundary.count = 1;
    boundary.source = ram_end - 128;
    test.submit(boundary);
    test.drain();

    test.write(plane_go, plane_address + 1);
    test.write(plane_go, ram_end - 60);
    test.write(plane_go, 0xfffffffc);
    test.write(control, 0);
    test.write(control, 2);
    test.drain(true);
    test.reset();
    test.drain();
}

void ordered(Test &test)
{
    Draw draw{false, framebuffer + 1, 8, 0xfdfcc156, 0x2003f881, flat, maps};
    // One active and eight waiting commands fit before the next GO stalls.
    for (unsigned i = 0; i < 9; ++i)
    {
        draw.pos += 0x89cf813;
        draw.column = i % 2;
        test.submit(draw, true, false);
        test.cycle({}, false);
        const auto level = (test.read_status(false) & level_mask) >> 1;
        check(level == i,
              "legacy queue reported the wrong level while filling");
    }
    const auto full = test.read_status(false);
    check((full & busy_bit) && ((full & level_mask) >> 1) == 8,
          "legacy FIFO did not report its full registered level");
    draw.pos += 0xfe731140;
    test.stage(draw, false);
    const Mmio go{Test::go_offset(draw), draw.cmap};
    check(!test.cycle(go, false).mmio_accepted, "full FIFO accepted GO");
    test.send(go);
    test.expect(draw);
    test.drain();
    check(test.mmio_waits > 0 && test.stalls > 0,
          "full queue did not exercise backpressure");

    // Keep the last masked write unaccepted while the CPU polls.
    draw = {false, framebuffer + 2, 0, 0x9fc2138a, 0, flat, maps};
    test.submit(draw, true, false);
    test.write(TEXEL_PIPELINE_V1_REG_POS, 0x135387f1, false);
    test.hold_next_store();
    check(test.remaining() == 1 && (test.read_status(false) & busy_bit),
          "STATUS forgot the stalled final pixel");
    test.drain();

    std::mt19937 random(0x177523cd);
    test.random_grants(0x9091c171);
    // Repeated addresses expose both address and payload reordering.
    for (unsigned i = 0; i < 192; ++i)
    {
        const Draw job{i % 3 != 0,
                       framebuffer + uint32_t(random() % 320),
                       uint32_t(random() % 33),
                       uint32_t(random()),
                       uint32_t(random()),
                       flat,
                       maps + 256 * uint32_t(random() % 7)};
        test.submit(job);
    }
    test.drain();
}

void reset(Test &test)
{
    const Draw draw{false, framebuffer + 1, 8, 0x9fb822cd, 0x02ce11b4, flat,
                    maps};
    test.submit(draw, true, false);
    test.submit(draw, true, false);
    const auto count = [&]
    {
        for (unsigned i = 0; i < 1000; ++i)
        {
            const auto request = test.cycle().sram;
            if (request && !request->write)
                return test.reads;
        }
        check(false, "failed to reach an accepted pixel read");
        return 0u;
    }();
    test.reset();
    test.drain();
    check(test.reads == count && test.stores == 0,
          "read or write escaped reset");

    test.submit(draw);
    for (unsigned i = 0; i < 1000 && test.stores == 0; ++i)
        test.cycle();
    check(test.stores > 0 && test.remaining() > 0,
          "failed to reach partial completion");
    test.hold_next_store();
    const auto committed = test.stores;
    test.reset();
    test.drain();
    check(test.stores == committed, "a stalled store escaped reset");

    Tables tables(test);
    Plane plane;
    plane.bounds[0] = {1, 3};
    plane.publish(test);
    test.write(plane_go, plane_address, false);
    bool descriptor_read = false;
    for (unsigned i = 0; i < 100 && !descriptor_read; ++i)
    {
        const auto request = test.cycle().sram;
        descriptor_read =
            request && !request->write && request->addr == plane_address;
    }
    check(descriptor_read,
          "failed to reset with a descriptor response outstanding");
    test.reset();
    test.drain();
    check(test.stores == committed, "aborted descriptor produced an output");

    PlaneOracle oracle;
    test.write(plane_go, plane_address);
    oracle.expect(test, tables, plane);
    test.drain();

    // Reset from each live setup state, including every resident-wall stage.
    // The preceding reset-at-response cases also check canceled owner tokens.
    const auto abort_in = [&](unsigned target, auto launch)
    {
        launch();
        for (unsigned i = 0; i < 2000 && test.setup_state() != target; ++i)
            test.cycle();
        check(test.setup_state() == target,
              "did not reach the setup reset state");
        const auto previous_stores = test.stores;
        test.reset();
        check(test.setup_state() == 0, "setup state survived reset");
        test.drain();
        check(test.stores == previous_stores,
              "a canceled setup state dispatched pixels");
    };

    for (unsigned state = 3; state <= 17; ++state)
        abort_in(state,
                 [&]
                 {
                     test.write(plane_go, plane_address);
                 });
    test.poke(tops, 199);
    test.poke(bottoms, 200);
    abort_in(1,
             [&]
             {
                 test.write(plane_go, plane_address);
             });
    abort_in(2,
             [&]
             {
                 test.write(control, 1);
             });

    const WallContext context;
    test.word(angles, 0u - context.center_angle);
    const Wall wall{0, 10, 11, 1, 5, directory, 3, true};
    for (unsigned state = 18; state <= 25; ++state)
    {
        context.publish(test);
        abort_in(state,
                 [&]
                 {
                     wall.submit(test);
                 });
    }
}

void planes(Test &test)
{
    Tables tables(test);
    auto plane = Plane{};
    // Demand both bound movement directions, an empty gap, endpoint x=319,
    // y=0/199, and runs spanning four byte-lane boundaries.
    plane.bounds[0] = {0, 5};
    plane.bounds[1] = {3, 7};
    plane.bounds[2] = {1, 3};
    for (unsigned x = 4; x < 20; ++x)
        plane.bounds[x] = {3, 6};
    plane.bounds[318] = {198, 199};
    plane.bounds[319] = {199, 199};
    plane.publish(test);
    PlaneOracle oracle;
    test.write(plane_go, plane_address);
    oracle.expect(test, tables, plane);
    test.drain();

    // Zero height hits the keys cleared by CONTROL and uses the prior row
    // arithmetic on previously visited rows. Untouched rows still use zeroes.
    plane.altitude = 0;
    plane.fixed_colormap = maps + 0x200;
    plane.bounds[32] = {50, 52};
    plane.publish(test);
    test.write(control, 1);
    oracle.clear();
    test.write(plane_go, plane_address);
    oracle.expect(test, tables, plane);
    test.drain();

    // Vary the geometry while testing unsigned angle wrap, arbitrary signed
    // products, and the saturation of the distance-based light index.
    std::mt19937 random(0x1d0ac034);
    test.random_grants(0xa06f0001);
    for (unsigned i = 0; i < 24; ++i)
    {
        plane = Plane{};
        plane.first = random() % 291;
        plane.last = plane.first + random() % 30;
        plane.altitude = (i % 2 == 0 ? 0x7f987de1u : 0x0060044au) + i;
        plane.viewx = random();
        plane.viewy = random();
        plane.viewangle = random();
        plane.xscale = random();
        plane.yscale = random();
        plane.fixed_colormap = i % 3 == 0 ? maps + 0x100 : 0;
        const unsigned top = random() % 150;
        for (unsigned x = plane.first; x <= plane.last; ++x)
        {
            if (random() % 5)
            {
                const auto start = top + random() % 25;
                plane.bounds[x] = {uint8_t(start),
                                   uint8_t(start + random() % 12)};
            }
        }
        plane.publish(test);
        test.write(plane_go, plane_address);
        oracle.expect(test, tables, plane);
        test.drain();
    }
    check(test.stalls > 0, "random grants did not deny a plane request");

    const auto stores = test.stores;
    plane = Plane{};
    plane.first = 319;
    plane.publish(test, ram_end - 64);
    test.write(plane_go, ram_end - 64);
    test.drain();
    check(test.stores == stores, "an empty plane wrote pixels");

    plane = Plane{};
    plane.last = 5;
    plane.bounds[0] = {0, 0};
    plane.publish(test);
    test.word(plane_address + 4 * TEXEL_PIPELINE_V1_PLANE_FINESINE,
              ram_end - 40956);
    test.write(plane_go, plane_address);
    test.drain(true);
    check(test.stores == stores, "malformed table interval generated pixels");
    test.write(status, error_bit);

    plane.fixed_colormap = ram_end;
    plane.publish(test);
    test.write(plane_go, plane_address);
    test.drain(true);
    check(test.stores == stores, "invalid fixed colormap generated pixels");
    test.write(status, error_bit);
    plane.fixed_colormap = 0;

    plane.bounds[5] = {199, 200};
    plane.publish(test);
    auto prefix = plane;
    prefix.bounds[5] = {};
    test.write(plane_go, plane_address);
    oracle.expect(test, tables, prefix);
    test.submit({false, framebuffer, 0, 0, 0, flat, maps});
    test.drain(true);
    test.write(status, error_bit);

    plane.bounds[5] = {};
    plane.publish(test);
    auto bad = tables.plane_light;
    std::fill(bad.begin(), bad.end(), ram_end - 4);
    test.words(plane_lights, bad);
    test.write(plane_go, plane_address);
    test.drain(true);
}

void walls(Test &test)
{
    Tables tables(test);
    WallContext context;
    for (unsigned x = 0; x < stride; ++x)
        tables.angle[x] = ((17 * x % 4096) << 19) - context.center_angle;
    test.words(angles, tables.angle);

    const Wall staged{319, 0, 199, 1, 0x0000a3a0, texture};
    staged.submit(test);
    test.drain(true);
    check(test.reads == 0, "WALL_GO without a context accessed SRAM");
    test.write(status, error_bit);

    test.write(wall_begin, 0);
    test.write(wall_data, framebuffer);
    test.write(wall_data, 1);
    staged.submit(test);
    test.drain(true);
    check(test.reads == 0, "partial wall context accessed SRAM");
    test.write(status, error_bit);
    context.publish(test);
    staged.submit(test);
    staged.expect(test, tables, context);
    test.drain();

    auto bad = staged;
    bad.scale = 0;
    bad.submit(test);
    bad.scale = 1;
    bad.x = 320;
    bad.submit(test);
    bad.x = 319;
    bad.high = 200;
    bad.submit(test);
    bad.low = 190;
    bad.high = 189;
    bad.submit(test);
    bad.low = 0;
    bad.tier = 0;
    bad.submit(test);
    bad.tier = 3;
    bad.source = ram_end - 127;
    bad.submit(test);
    bad.resident = true;
    bad.directory_log2 = 3;
    bad.source = ram_end - 28;
    bad.submit(test);
    bad.source = directory + 1;
    bad.submit(test);
    test.drain(true);
    test.write(status, error_bit);

    bad.source = directory;
    const auto good_entries = tables.columns;
    tables.columns.fill(ram_end - 124);
    test.words(directory, tables.columns);
    bad.submit(test);
    test.drain(true);
    test.write(status, error_bit);
    tables.columns = good_entries;
    test.words(directory, tables.columns);

    tables.angle[319] = (4096u << 19) - context.center_angle;
    test.words(angles, tables.angle);
    bad.submit(test);
    test.drain(true);
    test.write(status, error_bit);
    tables.angle[319] = (4095u << 19) - context.center_angle;
    test.words(angles, tables.angle);

    test.random_grants(0x81acca25);
    std::mt19937 random(0x53d23d11);
    for (unsigned i = 0; i < 144; ++i)
    {
        const bool resident = i % 3 != 0;
        const unsigned y = random() % 160;
        const uint32_t scale = std::array<uint32_t, 7>{1,         4095,
                                                       4096,      47 * 4096 - 1,
                                                       47 * 4096, 47 * 4096 + 1,
                                                       UINT32_MAX}[i % 7];
        const Wall wall{i < 4 ? stride - 1 : uint32_t(random() % stride),
                        i == 0 ? 199 : y,
                        i == 0 ? 199 : uint32_t(y + random() % 40),
                        1 + (i % 3),
                        scale,
                        resident ? directory : texture,
                        resident ? i % 4 : 0,
                        resident};
        wall.submit(test);
        wall.expect(test, tables, context);
    }
    test.drain();
    check(test.stalls > 0, "random grants did not deny a wall request");
}

void mixed(Test &test)
{
    Tables tables(test);
    WallContext first, second;
    second.center = 98;
    second.mid = {0xffaff123, 0x00123abc, 0xfffffc01};
    const Wall wall{7, 96, 110, 2, 0x003f7a11, texture};
    // The first wall keeps setup busy with grants withheld. Additional jobs
    // preserve both referenced contexts across attempt to open a third bank.
    first.publish(test, false);
    for (unsigned i = 0; i < 2; ++i)
    {
        wall.submit(test, false);
        wall.expect(test, tables, first);
    }
    second.publish(test, false);
    for (unsigned i = 0; i < 2; ++i)
    {
        wall.submit(test, false);
        wall.expect(test, tables, second);
    }
    const Mmio begin{wall_begin};
    check(!test.cycle(begin, false).mmio_accepted,
          "BEGIN overwrote a live context");
    test.send(begin);
    first.write_data(test);

    constexpr uint32_t descriptor2 = plane_address + 64;
    // Use disjoint backing for both in-flight planes and the existing tables.
    constexpr uint32_t plane2_bounds = ram_base + 0x29000;
    Plane plane;
    plane.first = 0;
    plane.last = 15;
    for (unsigned x = plane.first; x <= plane.last; ++x)
        plane.bounds[x] = {100, 109};
    plane.publish(test);
    auto next_plane = plane;
    next_plane.altitude = 0;
    next_plane.fixed_colormap = maps + 256;
    next_plane.bounds[5] = {};
    next_plane.publish(test, descriptor2, plane2_bounds, plane2_bounds + 256);

    PlaneOracle oracle;
    const Draw column{true,       framebuffer + 100 * stride + 7,
                      9,          0x7aff211a,
                      0x001f0ade, texture,
                      maps + 512};
    test.write(plane_go, plane_address);
    oracle.expect(test, tables, plane);
    test.submit(column);
    test.write(control, 1);
    oracle.clear();
    test.write(plane_go, descriptor2);
    oracle.expect(test, tables, next_plane);
    wall.submit(test);
    wall.expect(test, tables, first);
    test.submit(column);
    // An independent master updates an unused line during the busy window.
    // Distinct backings and overlapping output pixels isolate painter order.
    test.cycle({}, true, false, Request{ram_end - 4, 0x43210cff, 0xf, true});
    test.random_grants(0x1723521a);
    test.drain();
    check(test.overlap_edges > 0,
          "mixed work never overlapped setup and pixels");
}

#include "data_toggle.inl"

void captured(Test &test)
{
    // DEMO1 frame 1, wall run 2 tier 2 at x=261, the first two span rows
    // of plane 1, and the first sprite column. tools/span_gate captured
    // and independently checked these GO fields. Remap all addresses
    // to seeded SRAM, and crop the two spans to nine pixels apiece.
    Tables tables(test);
    WallContext context;
    context.center = 84;
    context.offset = 26738687;
    context.distance = 16774354;
    context.center_angle = 0x80000000;
    context.mid = {0, 2031616, 0};
    tables.angle[261] = 3909615616u;
    tables.tan[3361] = 103756;
    tables.wall_light[6] = maps + 256;
    test.word(angles + 4 * 261, tables.angle[261]);
    test.word(tangent + 4 * 3361, tables.tan[3361]);
    test.word(wall_lights + 4 * 6, tables.wall_light[6]);
    std::array<uint32_t, 64> pointers;
    pointers.fill(texture + 256);
    pointers[2] = texture;
    test.words(directory, pointers);

    Plane plane;
    plane.last = 8;
    plane.altitude = 2686976;
    plane.viewx = uint32_t(-14680064);
    plane.viewy = uint32_t(-40894464);
    plane.viewangle = 1073741824;
    plane.xscale = 409;
    plane.yscale = 0;
    for (unsigned x = 0; x <= plane.last; ++x)
        plane.bounds[x] = {130, 131};

    test.word(angles, 537395200);
    test.word(distances, 92789);
    test.word(slopes + 4 * 130, 225500);
    test.word(slopes + 4 * 131, 220752);
    test.word(sine + 4 * 3073, 46287);
    test.word(sine + 4 * 5121, uint32_t(-46394));
    test.word(plane_lights + 4 * 8, maps + 512);
    plane.publish(test);
    context.publish(test);
    const Wall wall{261, 72, 100, 2, 25875, directory, 6, true};
    wall.submit(test);
    test.expect({true, framebuffer + 72 * stride + 261, 28, 39748, 165989,
                 texture, maps + 256});
    test.write(plane_go, plane_address);
    test.expect({false, framebuffer + 130 * stride, 8, 1248234420, 59047936,
                 flat, maps + 512});
    test.expect({false, framebuffer + 131 * stride, 8, 1448056726, 57802752,
                 flat, maps + 512});
    test.submit({true, framebuffer + 87 * stride + 175, 5, 163807, 360437,
                 texture + 512, maps + 768});
    test.random_grants(0x41100531);
    test.drain();
}

} // namespace

int main(int argc, char **argv)
{
    check(argc == 3 || argc == 4,
          "usage: texel_pipeline_v1_test CASE COVERAGE [--write-ack]");
    const bool write_ack = argc == 4;
    if (write_ack)
        check(std::string_view(argv[3]) == "--write-ack",
              "unknown SRAM reply mode");
    Test bench(write_ack);
    const std::string_view test = argv[1];
    if (test == "mmio")
        mmio(bench);
    else if (test == "ordered")
        ordered(bench);
    else if (test == "reset")
        reset(bench);
    else if (test == "planes")
        planes(bench);
    else if (test == "walls")
        walls(bench);
    else if (test == "mixed")
        mixed(bench);
    else if (test == "data-toggle")
        data_toggle(bench);
    else if (test == "captured")
        captured(bench);
    else
        check(false, "unknown TP1 test");
    bench.finish(argv[2]);
}
