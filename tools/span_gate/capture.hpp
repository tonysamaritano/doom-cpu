#pragma once

#include "capture_symbols.hpp"
#include "verilated_sram.h"
#include <cassert>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <vector>

#define TP0(field) root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__##field

class SpanCapture
{
    std::ofstream events_, planes_, tables_, demand_;
    std::vector<char> demand_block_;
    const VerilatedSram &sram_;
    const std::vector<uint32_t> &rom_;
    uint64_t cycle_ = 0, frame_ = 1, plane_ = 0, begin_ = 0;
    uint32_t visplane_ = 0;
    bool snapshot_ = false, wrote_tables_ = false;

    uint8_t byte(uint32_t address) const
    {
        if (address >= RD32I_SRAM_BASE &&
            address - RD32I_SRAM_BASE < RD32I_SRAM_SIZE)
            return sram_[address - RD32I_SRAM_BASE];
        if (address / 4 < rom_.size())
            return rom_[address / 4] >> (8 * (address % 4));
        throw std::runtime_error("Capture address outside ROM and SRAM");
    }

    uint32_t word(uint32_t address) const
    {
        return uint32_t{byte(address)} | (uint32_t{byte(address + 1)} << 8) |
               (uint32_t{byte(address + 2)} << 16) |
               (uint32_t{byte(address + 3)} << 24);
    }

    template <typename Get>
    static void array(std::ostream &out, const char *name, int length, Get get)
    {
        out << ",\"" << name << "\":[";
        for (int i = 0; i < length; ++i)
        {
            if (i)
                out << ',';
            out << get(i);
        }
        out << ']';
    }

    void words(std::ostream &out, const char *name, uint32_t address,
               int length, bool signed_values = false) const
    {
        array(out, name, length,
              [&](int i) -> int64_t
              {
                  const uint32_t value = word(address + 4 * i);
                  return signed_values ? int64_t{static_cast<int32_t>(value)}
                                       : int64_t{value};
              });
    }

    void dump_plane()
    {
        using namespace capture_symbols;
        if (!wrote_tables_)
        {
            tables_ << "{\"angle_to_fine_shift\":19";
            words(tables_, "finesine", finesine, 8192, true);
            words(tables_, "finecosine", word(finecosine), 8192, true);
            tables_ << "}\n";
            wrote_tables_ = true;
        }
        const int minx = word(visplane_ + 12);
        const int maxx = word(visplane_ + 16);
        if (minx < 0 || maxx >= 320 || minx > maxx)
            throw std::runtime_error("Unexpected normal visplane bounds");
        const auto signed_word = [&](uint32_t address)
        {
            return static_cast<int32_t>(word(address));
        };
        planes_ << "{\"frame\":" << frame_ << ",\"id\":" << plane_
                << ",\"begin_cycle\":" << begin_
                << ",\"ready_cycle\":" << cycle_ << ",\"minx\":" << minx
                << ",\"maxx\":" << maxx
                << ",\"height\":" << signed_word(visplane_)
                << ",\"picnum\":" << word(visplane_ + 4)
                << ",\"lightlevel\":" << signed_word(visplane_ + 8)
                << ",\"viewx\":" << signed_word(viewx)
                << ",\"viewy\":" << signed_word(viewy)
                << ",\"viewz\":" << signed_word(viewz)
                << ",\"viewangle\":" << word(viewangle)
                << ",\"basexscale\":" << signed_word(basexscale)
                << ",\"baseyscale\":" << signed_word(baseyscale)
                << ",\"fixedcolormap\":" << word(fixedcolormap)
                << ",\"source\":" << word(ds_source)
                << ",\"framebuffer\":" << word(ylookup) + word(columnofs);
        array(planes_, "top", maxx - minx + 3,
              [&](int i)
              {
                  return unsigned(byte(visplane_ + 21 + minx - 1 + i));
              });
        array(planes_, "bottom", maxx - minx + 3,
              [&](int i)
              {
                  return unsigned(byte(visplane_ + 343 + minx - 1 + i));
              });
        words(planes_, "planezlight", word(planezlight), 128);
        words(planes_, "distscale", distscale, 320, true);
        words(planes_, "yslope", yslope, 200, true);
        words(planes_, "xtoviewangle", xtoviewangle, 321);
        words(planes_, "ylookup", ylookup, 200);
        words(planes_, "columnofs", columnofs, 320, true);
        words(planes_, "cachedheight", cachedheight, 200, true);
        words(planes_, "cacheddistance", cacheddistance, 200, true);
        words(planes_, "cachedxstep", cachedxstep, 200, true);
        words(planes_, "cachedystep", cachedystep, 200, true);
    }

    void event(const char *name, uint32_t a = 0, uint32_t b = 0, uint32_t c = 0,
               uint32_t d = 0, uint32_t e = 0, uint32_t f = 0, uint32_t g = 0)
    {
        events_ << cycle_ << ',' << frame_ << ',' << name << ',' << a << ','
                << b << ',' << c << ',' << d << ',' << e << ',' << f << ',' << g
                << '\n';
    }

    void flush_demand()
    {
        demand_.write(demand_block_.data(), demand_block_.size());
        demand_block_.clear();
    }

  public:
    SpanCapture(const std::filesystem::path &path, const VerilatedSram &sram,
                const std::vector<uint32_t> &rom)
        : events_(path / "events.csv"), planes_(path / "planes.jsonl"),
          tables_(path / "tables.json"),
          demand_(path / "demand.bin", std::ios::binary), sram_(sram), rom_(rom)
    {
        if (!events_ || !planes_ || !tables_ || !demand_)
            throw std::runtime_error("Cannot open span capture outputs");
        events_ << "cycle,frame,event,a,b,c,d,e,f,g\n";
        demand_block_.reserve(65536);
    }

    void sample(const Vrisc_doom_soc &soc, uint64_t cycle, bool retiring,
                uint32_t pc, uint32_t frame_pc)
    {
        using namespace capture_symbols;
        cycle_ = cycle;
        const auto &root = *soc.rootp;
        const unsigned grants = soc.reset ? 0 : soc.sim_sram_grants;
        if (grants & 2)
            throw std::runtime_error(
                "Unexpected DMA activity in benchmark profile");
        demand_block_.push_back(
            grants | (soc.sim_texel_busy && !soc.reset ? 32 : 0) |
            (!soc.reset && TP0(active) && !TP0(column) ? 64 : 0) |
            (!soc.reset && TP0(sram_req_valid) ? 128 : 0) |
            (grants &&
                     root.risc_doom_soc__DOT__with_sram0__DOT__arbiter__DOT__ram_req_write
                 ? 16
                 : 0));
        if (demand_block_.size() == demand_block_.capacity())
            flush_demand();
        if (soc.reset)
            return;

        const unsigned queued = TP0(queue_level);
        if (TP0(enqueue))
        {
            const uint32_t go =
                root.risc_doom_soc__DOT__core__DOT__memory__DOT__req_data;
            event(TP0(column_go) ? "column_go" : "span_go", TP0(shadow_dest),
                  TP0(shadow_count), TP0(shadow_pos), TP0(shadow_step),
                  TP0(shadow_source), go & 0xffffff00, queued);
        }
        if (soc.sim_texel_status_poll)
            event("status_read", soc.sim_texel_busy, queued);
        if (soc.sim_texel_submit_stall)
            event("go_stall", soc.sim_texel_busy, queued);
        if (!retiring)
            return;

        const auto reg = [&](int i)
        {
            return root
                .risc_doom_soc__DOT__core__DOT__regfile__DOT__registers[i - 1];
        };
        switch (pc)
        {
        case render_begin:
            event("render_begin");
            break;
        case render_end:
            event("render_end");
            break;
        case draw_planes_end:
            event("draw_planes_end");
            break;
        case sky_begin:
            event("sky_begin");
            break;
        case masked_begin:
            event("masked_begin");
            break;
        case flat_cache_begin:
            event("flat_cache_begin", plane_, reg(3), reg(4));
            break;
        case flat_cache_end:
            event("flat_cache_end", plane_, reg(3));
            break;
        case zone_alloc:
            if (visplane_)
                event("zone_alloc", plane_, reg(3), reg(4));
            break;
        case zone_free:
            if (visplane_)
                event("zone_free", plane_, reg(3));
            break;
        case normal_begin:
            if (visplane_)
                throw std::runtime_error("A normal visplane was already open");
            visplane_ = reg(24);
            begin_ = cycle_;
            ++plane_;
            event("normal_begin", plane_);
            break;
        case normal_release:
            if (visplane_)
                event("normal_release", plane_);
            break;
        case normal_end:
            if (visplane_)
            {
                if (!snapshot_)
                    throw std::runtime_error(
                        "Normal visplane did not reach R_MakeSpans");
                planes_ << ",\"end_cycle\":" << cycle_ << "}\n";
                event("normal_end", plane_);
                visplane_ = 0;
                snapshot_ = false;
            }
            break;
        case make_begin:
            if (!snapshot_)
            {
                dump_plane();
                event("normal_ready", plane_, word(planeheight));
                snapshot_ = true;
            }
            event("make_begin", reg(3), reg(4), reg(5), reg(6), reg(7));
            break;
        case make_end:
            event("make_end");
            break;
        case map_begin:
            event("map_begin", reg(3), reg(4), reg(5));
            break;
        case map_draw:
            event("map_draw");
            break;
        case map_end:
            event("map_end");
            break;
        default:
            if (pc == frame_pc)
            {
                event("frame");
                ++frame_;
            }
            break;
        }
    }

    bool finish()
    {
        flush_demand();
        demand_.close();
        events_.close();
        planes_.close();
        tables_.close();
        return demand_ && events_ && planes_ && tables_ && !visplane_ &&
               frame_ == 41;
    }
};
#undef TP0
