#include "../peripheral_test.h"
#include "Vcached_graphics.h"
#include "Vcached_graphics___024root.h"
#include "texel_pipeline_v1_regs.h"
#include <array>

namespace
{
constexpr unsigned frame = 0x10040000, source = frame + 0x10000;
constexpr unsigned cmap = frame + 0x11000, scratch = frame + 0x20000;
constexpr unsigned tp = 0x40000040;
constexpr unsigned status = tp + TEXEL_PIPELINE_V1_REG_STATUS;
constexpr unsigned busy = TEXEL_PIPELINE_V1_STATUS_BUSY;
constexpr unsigned error = TEXEL_PIPELINE_V1_STATUS_ERROR;
constexpr unsigned span = tp + TEXEL_PIPELINE_V1_REG_SPAN_GO;
constexpr unsigned column = tp + TEXEL_PIPELINE_V1_REG_COLUMN_GO;
constexpr unsigned plane = tp + TEXEL_PIPELINE_V1_REG_PLANE_GO;

enum class Reply
{
    None,
    Posted,
    Fault,
    Read
};

class Graphics
{
    VerilatedContext context;
    Vcached_graphics dut{&context};
    unsigned cpu_period, gfx_period, cpu_edge = 0, gfx_edge = 1;
    unsigned draws = 0, result = 0;
    Reply pending = Reply::None;
    unsigned ring = 0, submitted = 0, completed = 0, reused = 0;
    bool blocked = false, early = false;

    // End each slot's lifetime at setup completion. Pixel commands still
    // refer to the flat and map, which remain immutable throughout the test.
    static constexpr unsigned maps = frame + 65536, sine = maps + 34 * 256,
                              slopes = sine + 10240 * 4, scales = slopes + 800,
                              angles = scales + 1280, records = angles + 1280,
                              stride = 64 + 644 + 512,
                              flats = records + 16 * stride;

    void observe_planes()
    {
        const auto &r = *dut.rootp;
        const auto address = r.cached_graphics__DOT__address;
        if (r.cached_graphics__DOT__offer && address == plane &&
            !r.cached_graphics__DOT__take)
        {
            check(
                r.cached_graphics__DOT__with_tp1__DOT__tp1__DOT__queue_level ==
                    TEXEL_PIPELINE_V1_SETUP_QUEUE_DEPTH,
                "plane GO stalled without a full setup queue");
            blocked = true;
        }
        // The first edge word is the first store to each reused record.
        // Observe acceptance in the graphics domain, after the async FIFO.
        if (r.cached_graphics__DOT__take && r.cached_graphics__DOT__write &&
            address >= records && address < flats &&
            (address - records) % stride == 64 && submitted >= ring)
        {
            ++reused;
            early |= completed <= submitted - ring;
        }
        submitted += r.cached_graphics__DOT__with_tp1__DOT__tp1__DOT__enqueue;
        completed +=
            r.cached_graphics__DOT__with_tp1__DOT__tp1__DOT__setup__DOT__done;
    }

    void rise(bool cpu, bool gfx)
    {
        if (gfx)
        {
            if (ring && !dut.gfx_reset)
                observe_planes();
            draws += dut.sim_draw;
            gfx_edge += gfx_period;
        }
        dut.clk = cpu;
        dut.gfx_clk = gfx;
        dut.eval();
        dut.clk = dut.gfx_clk = 0;
        dut.eval();
    }

    // Sample requests and replies before the CPU edge, even when the two
    // rising edges coincide. A posted reply can overlap the next request.
    bool cycle(bool fault = false)
    {
        check(cpu_edge < (ring ? 10'000'000u : 2'000'000u),
              "graphics test timeout");
        dut.eval();
        while (gfx_edge < cpu_edge)
            rise(false, true);
        const bool accepted = dut.req_valid && dut.req_ready;
        if (dut.reset)
        {
            check(!dut.req_ready && !dut.rsp_valid, "handshake under reset");
            pending = Reply::None;
        }
        else
        {
            if (pending != Reply::Read)
                check(dut.rsp_valid == (pending != Reply::None),
                      "missing next-cycle or unsolicited response");
            if (dut.rsp_valid)
            {
                check(dut.rsp_fault == (pending == Reply::Fault),
                      "incorrect graphics access fault");
                result = dut.rsp_data;
                pending = Reply::None;
            }
            if (accepted)
            {
                check(pending == Reply::None, "request bypassed stalled read");
                pending = fault           ? Reply::Fault
                          : dut.req_write ? Reply::Posted
                                          : Reply::Read;
            }
        }
        rise(true, gfx_edge == cpu_edge);
        cpu_edge += cpu_period;
        return accepted;
    }

    void idle(unsigned cycles)
    {
        while (cycles--)
            cycle();
    }

    void advance_to(unsigned time)
    {
        while (cpu_edge < time)
            cycle();
        while (gfx_edge < time)
            rise(false, true);
    }

    void reset(unsigned gfx_delay = 0)
    {
        dut.req_valid = 0;
        dut.reset = 1;
        if (gfx_delay)
            advance_to(cpu_edge + gfx_delay * gfx_period);
        dut.gfx_reset = 1;
        idle(10);
        dut.reset = dut.gfx_reset = 0;
        draws = 0;
        idle(12);
    }

    void offer(unsigned address, bool write, unsigned data, unsigned mask)
    {
        dut.req_addr = address;
        dut.req_write = write;
        dut.req_control = (address >> 6) == (tp >> 6);
        dut.req_lcd = 0;
        dut.req_data = data;
        dut.req_mask = mask;
        dut.req_valid = 1;
    }

    void send(unsigned address, bool write, unsigned data, unsigned mask,
              bool fault)
    {
        offer(address, write, data, mask);
        while (!cycle(fault))
            ;
        dut.req_valid = 0;
    }

    void write(unsigned address, unsigned data, unsigned mask = 15)
    {
        send(address, true, data, mask, false);
    }

    unsigned read(unsigned address)
    {
        send(address, false, 0, 15, false);
        while (pending == Reply::Read)
            cycle();
        return result;
    }

    void fence()
    {
        unsigned value;
        do
        {
            value = read(status);
            check(!(value & error), "unexpected TP1 error");
        } while (value & busy);
        check(value == 0, "nonempty queue after fence");
    }

    void memory()
    {
        write(frame, 0x11223344);
        write(frame, 0xabcdefff, 5);
        send(frame, false, 0, 15, false);
        write(frame, 0x12345678, 10);
        check(result == 0x11cd33ff, "read did not see earlier byte stores");
        check(read(frame) == 0x12cd56ff, "partial framebuffer overwrite");
        // Cancel a read both in the command FIFO and as the reply starts
        // crossing back (two synchronizer edges, dequeue, issue, response).
        for (unsigned delay : {0, 5})
        {
            send(frame, false, 0, 15, false);
            if (delay)
                advance_to(gfx_edge + (delay - 1) * gfx_period + 1);
            check(pending == Reply::Read, "expected outstanding read");
            reset(2);
            check(read(status) == 0, "stale read reply after reset");
            check(read(frame) == 0x12cd56ff, "reset lost committed SRAM");
        }

        // Prime every FIFO slot with a different store. A drained, nonzero
        // read pointer must not replay stale stores on calibration loss.
        reset();
        for (unsigned i = 0; i < 16; ++i)
            write(frame, i);
        check(read(frame) == 15, "failed to drain before reset");
        reset(2);
        check(read(frame) == 15, "replayed stale FIFO entry on skewed reset");
    }

    void registers()
    {
        write(tp + TEXEL_PIPELINE_V1_REG_DEST, frame);
        write(tp + TEXEL_PIPELINE_V1_REG_COUNT, 3);
        write(tp + TEXEL_PIPELINE_V1_REG_POS, 0);
        write(tp + TEXEL_PIPELINE_V1_REG_STEP, 1u << 26);
        write(tp + TEXEL_PIPELINE_V1_REG_SOURCE, source);
        // Invalid job data is a legal bus transaction with a sticky error.
        write(span, cmap + 1);
        check(read(status) == error, "invalid job did not set error");
        for (unsigned mask = 0; mask < 15; ++mask)
        {
            send(status, true, error, mask, true);
            send(status, false, 0, mask, true);
        }
        check(read(status) == error && !draws, "fault cleared sticky error");
        write(status, error);
        check(read(status) == 0, "sticky error did not clear");
        for (unsigned mask = 0; mask < 15; ++mask)
        {
            send(tp + TEXEL_PIPELINE_V1_REG_DEST, true, scratch, mask, true);
            send(span, true, cmap, mask, true);
        }
        for (unsigned offset = 0; offset < 64; ++offset)
        {
            if (tp + offset != status)
                send(tp + offset, false, 0, 15, true);
            if (offset % 4 || offset > TEXEL_PIPELINE_V1_REG_CONTROL)
                send(tp + offset, true, scratch, 15, true);
        }
        check(read(status) == 0 && !draws, "fault changed TP1 state");

        // Stage the framebuffer, texture and palette immediately before GO.
        // A faulting DEST or GO above must neither redirect nor add a draw.
        write(frame, 0xdeadbeef);
        write(source, 0x02000301);
        write(cmap, 0x8b693417);
        write(span, cmap);
        fence();
        check(draws == 1 && read(frame) == 0x69178b34, "staged span mismatch");
        write(cmap, 0xff00, 2);
        write(span, cmap);
        fence();
        check(draws == 2 && read(frame) == 0x69178bff, "stale colormap");
    }

    void full(bool cancel)
    {
        reset();
        constexpr unsigned height = TEXEL_PIPELINE_V1_HEIGHT;
        constexpr unsigned last =
            frame + (height - 1) * TEXEL_PIPELINE_V1_STRIDE;
        write(last, 0x12345678);
        write(scratch, 0xdeadbeef);
        write(source, 0);
        write(cmap, 0x42);
        write(tp + TEXEL_PIPELINE_V1_REG_DEST, frame);
        write(tp + TEXEL_PIPELINE_V1_REG_SOURCE, source);
        write(tp + TEXEL_PIPELINE_V1_REG_COUNT, height - 1);
        check(read(status) == 0, "unexpected work before burst");

        // One active column and eight queued columns hold the tenth GO
        // in the graphics offer register. Fill all 16 FIFO slots behind it.
        for (unsigned i = 0; i < 10; ++i)
            write(column, cmap);
        for (unsigned i = 0; i < 16; ++i)
            write(scratch + 4 * i, 100 + i);
        offer(scratch + 64, true, 116, 15);
        for (unsigned i = 0; i < 8; ++i)
            check(!cycle(), "queue accepted more than 16 writes behind GO");
        check(draws < height,
              "failed to fill FIFO before first column drained");
        if (cancel)
        {
            reset();
            check(read(status) == 0 && read(scratch) == 0xdeadbeef && !draws,
                  "queued work survived reset");
            return;
        }
        write(scratch + 64, 116);
        check(draws >= height, "queued store passed blocked GO");
        check(read(status) & busy, "lost work under backpressure");
        fence();
        check(draws == 10 * height && read(last) == 0x12345642,
              "missing or repeated column after fence");
        for (unsigned i = 0; i <= 16; ++i)
            check(read(scratch + 4 * i) == 100 + i, "lost queued store");
    }

  public:
    Graphics(unsigned cpu, unsigned gfx) : cpu_period(cpu), gfx_period(gfx)
    {
    }

    void planes(unsigned count, bool expect_early)
    {
        reset();
        ring = count;
        constexpr unsigned jobs = 48, rows = 4, words = rows * 320 / 4;
        static_assert(flats + 8 * 4096 <= frame + 256 * 1024);
        auto repeat = [](unsigned byte)
        {
            return byte * 0x01010101u;
        };
        auto texture = [](unsigned job)
        {
            return (job + job / 16) % 8;
        };
        for (unsigned i = 0; i < 16000; ++i)
            write(frame + i * 4, repeat(0xcc));
        for (unsigned map = 0; map < 34; ++map)
            for (unsigned i = 0; i < 256; i += 4)
                write(maps + 256 * map + i,
                      repeat(1 + map * 8 + i % 8) + 0x03020100u);
        for (unsigned i = 0; i < 10240; ++i)
            write(sine + i * 4, 0);
        for (unsigned i = 0; i < 320; ++i)
        {
            if (i < 200)
                write(slopes + 4 * i, 65536);
            write(scales + 4 * i, 65536);
            write(angles + 4 * i, 0);
        }
        for (unsigned i = 0; i < 8 * 4096; i += 4)
            write(flats + i, repeat(i / 4096));

        // Each plane covers four different rows. Post the entire stream
        // without draining setup, as arty_plane does across ring wraps.
        for (unsigned j = 0; j < jobs; ++j)
        {
            const unsigned slot = records + (j % ring) * stride;
            const unsigned edges = slot + 64, lights = edges + 644;
            std::array<uint8_t, 644> limits;
            limits.fill(0xff);
            for (unsigned x = 0; x < 320; ++x)
            {
                limits[1 + x] = j * rows;
                limits[323 + x] = j * rows + rows - 1;
            }
            for (unsigned i = 0; i < limits.size(); i += 4)
            {
                unsigned data = 0;
                for (unsigned lane = 0; lane < 4; ++lane)
                    data |= unsigned(limits[i + lane]) << (lane * 8);
                write(edges + i, data);
            }
            for (unsigned i = 0; i < 128; ++i)
                write(lights + 4 * i, maps + 256 * (j % 24));
            std::array<unsigned, TEXEL_PIPELINE_V1_PLANE_WORDS> descriptor{};
            descriptor[TEXEL_PIPELINE_V1_PLANE_FRAMEBUFFER] = frame;
            descriptor[TEXEL_PIPELINE_V1_PLANE_SOURCE] =
                flats + 4096 * texture(j);
            descriptor[TEXEL_PIPELINE_V1_PLANE_TOP] = edges + 1;
            descriptor[TEXEL_PIPELINE_V1_PLANE_BOTTOM] = edges + 323;
            descriptor[TEXEL_PIPELINE_V1_PLANE_RANGE] =
                319u << TEXEL_PIPELINE_V1_PLANE_MAXX_SHIFT;
            descriptor[TEXEL_PIPELINE_V1_PLANE_HEIGHT] = (j + 1) << 20;
            descriptor[TEXEL_PIPELINE_V1_PLANE_YSLOPE] = slopes;
            descriptor[TEXEL_PIPELINE_V1_PLANE_DISTSCALE] = scales;
            descriptor[TEXEL_PIPELINE_V1_PLANE_XTOVIEWANGLE] = angles;
            descriptor[TEXEL_PIPELINE_V1_PLANE_FINESINE] = sine;
            descriptor[TEXEL_PIPELINE_V1_PLANE_LIGHT] = lights;
            for (unsigned i = 0; i < descriptor.size(); ++i)
                write(slot + 4 * i, descriptor[i]);
            write(plane, slot);
        }
        fence();
        check(blocked && submitted == jobs && completed == jobs &&
                  reused == jobs - ring && draws == jobs * words,
              "plane stream failed to exercise backpressure and reuse");
        unsigned wrong = 0;
        for (unsigned i = 0; i < 16000; ++i)
        {
            const unsigned j = i / words;
            const unsigned color =
                j < jobs ? 1 + (j % 24) * 8 + texture(j) : 0xcc;
            wrong += read(frame + 4 * i) != repeat(color);
        }
        check(early == expect_early && (wrong != 0) == expect_early,
              "unexpected plane reuse or framebuffer mismatch");
        dut.final();
    }

    void run()
    {
        reset();
        memory();
        registers();
        full(true);
        full(false);
        idle(16);
        dut.final();
    }
};
} // namespace

int main(int argc, char **argv)
{
    if (argc == 2 && std::string_view(argv[1]) == "planes")
    {
        constexpr unsigned capacity = TEXEL_PIPELINE_V1_SETUP_QUEUE_DEPTH + 1;
        Graphics(5, 13).planes(16, false);
        Graphics(5, 13).planes(capacity + 1, false);
        // A ring as small as the queue plus the active job must expose
        // a premature overwrite and an incorrect image in this stream.
        Graphics(5, 13).planes(capacity, true);
        return 0;
    }
    check(argc == 1, "unknown graphics test");
    Graphics(5, 13).run(); // 65 MHz CPU, 25 MHz graphics.
    Graphics(11, 3).run();
}
