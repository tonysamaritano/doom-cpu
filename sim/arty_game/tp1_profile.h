#pragma once

#include "Varty_game_soc.h"
#include "Varty_game_soc___024root.h"
#include "texel_pipeline_v1_regs.h"
#include <cstdint>
#include <ostream>
#include <stdexcept>
#include <vector>

struct Tp1Activity
{
    bool setup, pixel;
};

inline Tp1Activity tp1_activity(const Varty_game_soc &soc)
{
#define TP1(net)                                                               \
    soc.rootp->arty_game_soc__DOT__video__DOT__with_tp1__DOT__tp1__DOT__##net
    return {bool(TP1(setup_busy)),
            TP1(pixels__DOT__active) || TP1(pixels__DOT__queue_level) != 0};
#undef TP1
}

// Passive observer of the Verilated Arty graphics domain. Capture the
// accepted operation before each rising edge, even on coincident clocks.
class Tp1Profile
{
    struct Counters
    {
        uint64_t cpu = 0, retired = 0, gfx = 0;
        uint64_t setup = 0, pixel = 0, both = 0;
        uint64_t grants = 0, other = 0, denied = 0;
        uint64_t setup_reads = 0, texels = 0, refill = 0, mapped = 0;
        uint64_t columns = 0, spans = 0, column_writes = 0, span_writes = 0;
        uint64_t span_pixels = 0, column_pixels = 0;
        uint64_t status = 0, status_busy = 0, mmio_stall = 0;
        uint64_t setup_full = 0, pixel_full = 0, setup_wait = 0;
        uint64_t commands = 0, fb = 0, other_writes = 0;
        uint64_t fifo_wait = 0, fence_wait = 0, present_wait = 0;
        uint64_t fence_span = 0, fence_column = 0, present_copy = 0;
    } current;
    std::vector<Counters> markers;
    bool status_read = false, saw_busy = false;
    uint64_t first_poll = 0, spans = 0, columns = 0;

  public:
    // Measure CPU exposure separately from a blocked GO on the graphics
    // side. A single idle STATUS probe is not a wait. A polling sequence
    // spans its first accepted read through the first subsequent idle reply.
    void sample_cpu(const Varty_game_soc &soc, uint64_t cycle)
    {
        const auto &root = *soc.rootp;
#define SOC(net) root.arty_game_soc__DOT__##net
#define VIDEO(net) SOC(video__DOT__##net)
#if SIMULATE_LCD
        // PRESENT holds a blocking read through the snapshot, even after
        // the request has acquired a slot in the graphics FIFO.
        current.present_copy += VIDEO(pending) && VIDEO(presenting);
#endif
        if (status_read && VIDEO(returning))
        {
            status_read = false;
            if (VIDEO(rsp_data) & TEXEL_PIPELINE_V1_STATUS_BUSY)
                saw_busy = true;
            else
            {
                if (saw_busy)
                {
                    current.fence_wait += cycle - first_poll;
                    current.fence_span += spans;
                    current.fence_column += columns;
                }
                first_poll = spans = columns = 0;
                saw_busy = false;
            }
        }
        if (VIDEO(accepted) && !SOC(write) &&
            SOC(address) == TP1_BASE + TEXEL_PIPELINE_V1_REG_STATUS)
        {
            if (!first_poll)
                first_poll = cycle;
            status_read = true;
        }
        if (SOC(offered) && SOC(display) && !VIDEO(accepted) &&
            !VIDEO(pending) && !first_poll)
        {
#if SIMULATE_LCD
            if (VIDEO(present))
                ++current.present_wait;
            else
#endif
                ++current.fifo_wait;
        }
#undef VIDEO
#undef SOC
    }

    void sample(const Varty_game_soc &soc)
    {
        const auto &root = *soc.rootp;
#define VIDEO(net) root.arty_game_soc__DOT__video__DOT__##net
#define TP1(net) VIDEO(with_tp1__DOT__tp1__DOT__##net)
#define PIXEL(net) TP1(pixels__DOT__##net)
        auto &m = current;
        const auto [setup, pixel] = tp1_activity(soc);
        if (first_poll && PIXEL(active))
            ++(PIXEL(column) ? columns : spans);
        ++m.gfx;
        m.setup += setup;
        m.pixel += pixel;
        m.both += setup && pixel;

        // Port zero has priority, including the LCD copy. Count requests
        // denied by that port separately from setup waiting behind pixels.
        const unsigned grants = VIDEO(arbiter__DOT__accepted);
        const bool other = grants & 1;
        const bool reading = TP1(setup__DOT__read_valid);
        m.grants += (grants & 2) != 0;
        m.other += other;
        m.denied += other && (reading || PIXEL(request_owner) != 0);
        m.setup_reads += TP1(setup_accepted);
        m.texels += PIXEL(texel_accepted);
        m.mapped += PIXEL(mapped_pixel);
        m.refill +=
            PIXEL(sram_accepted) && !PIXEL(texel_accepted) && !soc.sim_draw;
        m.setup_wait += reading && !TP1(select_setup);
        m.setup_full += TP1(queue_level) == TEXEL_PIPELINE_V1_SETUP_QUEUE_DEPTH;
        m.pixel_full += PIXEL(queue_level) == 8;
        m.commands += PIXEL(enqueue);
        const bool status = TP1(mmio_accept) && !VIDEO(write);
        m.status += status;
        m.status_busy += status && (setup || pixel);
        m.mmio_stall += VIDEO(offer) && VIDEO(control) && !VIDEO(take);
        if (other && VIDEO(arbiter__DOT__ram_req_write))
        {
            ++m.other_writes;
            m.fb += VIDEO(address) - GRAPHICS_BASE <
                    TEXEL_PIPELINE_V1_WIDTH * TEXEL_PIPELINE_V1_HEIGHT;
        }
        if (soc.sim_draw)
        {
            const unsigned bytes =
                __builtin_popcount(VIDEO(arbiter__DOT__ram_req_mask));
            const bool column = PIXEL(column);
            const bool done = PIXEL(write_count) == 0;
            if (column)
            {
                ++m.column_writes;
                m.column_pixels += bytes;
                m.columns += done;
            }
            else
            {
                ++m.span_writes;
                m.span_pixels += bytes;
                m.spans += done;
            }
        }
#undef PIXEL
#undef TP1
#undef VIDEO
    }

    void mark(uint64_t cycles, uint64_t retired)
    {
        if (status_read || first_poll)
            throw std::runtime_error("Unfinished TP1 poll at frame marker");
        current.cpu = cycles;
        current.retired = retired;
        markers.push_back(current);
    }

    bool empty() const
    {
        return markers.empty();
    }

    void write(std::ostream &out) const
    {
        out << "frame,cpu,retired,gfx,setup,pixel,both,grants,other,denied,"
               "setup_reads,texels,refill,mapped,columns,spans,column_writes,"
               "span_writes,span_pixels,column_pixels,status,status_busy,"
               "mmio_stall,setup_full,pixel_full,setup_wait,commands,"
               "fb,other_writes,fifo_wait,fence_wait,"
               "present_wait,fence_span,fence_column,present_copy\n";
        unsigned frame = 0;
        for (const auto &m : markers)
        {
            out << ++frame;
            for (auto value : {m.cpu,           m.retired,     m.gfx,
                               m.setup,         m.pixel,       m.both,
                               m.grants,        m.other,       m.denied,
                               m.setup_reads,   m.texels,      m.refill,
                               m.mapped,        m.columns,     m.spans,
                               m.column_writes, m.span_writes, m.span_pixels,
                               m.column_pixels, m.status,      m.status_busy,
                               m.mmio_stall,    m.setup_full,  m.pixel_full,
                               m.setup_wait,    m.commands,    m.fb,
                               m.other_writes,  m.fifo_wait,   m.fence_wait,
                               m.present_wait,  m.fence_span,  m.fence_column,
                               m.present_copy})
                out << ',' << value;
            out << '\n';
        }
    }
};
