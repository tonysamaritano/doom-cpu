#pragma once

#include "capture_symbols.hpp"
#include "verilated_sram.h"
#include <cassert>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <set>
#include <stdexcept>
#include <tuple>
#include <vector>

#define TP0(field) root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__##field
#define SPAN_CORE(field) risc_doom_soc__DOT__processor__DOT__core__DOT__##field

class SpanCapture
{
    std::ofstream events_, planes_, tables_, demand_, walls_, textures_;
    std::vector<char> demand_block_;
    const VerilatedSram &sram_;
    const std::vector<uint32_t> &rom_;
    uint64_t cycle_ = 0, frame_ = 1, plane_ = 0, begin_ = 0;
    uint32_t visplane_ = 0, wall_run_ = 0, wall_tier_ = 0;
    uint32_t wall_texture_ = 0, wall_column_ = 0;
    uint32_t wall_next_ = 0, column_scope_ = 0;
    bool wall_open_ = false, engine_active_ = false, engine_column_ = false;
    std::set<uint32_t> texture_ids_;
    bool snapshot_ = false, wrote_tables_ = false;

    // The pinned benchmark can be captured from either generation of the
    // Verilated SoC. Prefer the shared CPU boundary when the model has it.
    template <class Root,
              class = decltype(Root::SPAN_CORE(memory__DOT__req_data))>
    static auto core_signals(const Root &root, int)
    {
        return std::tie(root.SPAN_CORE(memory__DOT__req_data),
                        root.SPAN_CORE(regfile__DOT__registers));
    }

    template <class Root> static auto core_signals(const Root &root, long)
    {
        return std::tie(
            root.risc_doom_soc__DOT__core__DOT__memory__DOT__req_data,
            root.risc_doom_soc__DOT__core__DOT__regfile__DOT__registers);
    }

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

    uint16_t half(uint32_t address) const
    {
        return uint16_t{byte(address)} | (uint16_t{byte(address + 1)} << 8);
    }

    void dump_texture(uint32_t id)
    {
        using namespace capture_symbols;
        if (!id || !texture_ids_.insert(id).second)
            return;
        const uint32_t mask = word(word(texturewidthmask) + id * 4);
        if (mask >= 4096)
            throw std::runtime_error("Unexpected texture width mask");
        const auto lumps = word(word(texturecolumnlump) + id * 4);
        const auto offsets = word(word(texturecolumnofs) + id * 4);
        textures_ << "{\"texture\":" << id << ",\"mask\":" << mask;
        array(textures_, "lumps", mask + 1,
              [&](unsigned i)
              {
                  return static_cast<int16_t>(half(lumps + 2 * i));
              });
        array(textures_, "offsets", mask + 1,
              [&](unsigned i)
              {
                  return half(offsets + 2 * i);
              });
        textures_ << "}\n";
    }

    void dump_wall()
    {
        using namespace capture_symbols;
        const uint32_t first = word(rw_x), stop = word(rw_stopx);
        if (first > stop || stop > 320)
            throw std::runtime_error("Unexpected wall clipping bounds");
        walls_ << "{\"frame\":" << frame_ << ",\"id\":" << wall_run_
               << ",\"begin_cycle\":" << cycle_;
#define WALL_FIELD(field)                                                      \
    walls_ << ",\"" #field "\":" << static_cast<int32_t>(word(field))
        WALL_FIELD(rw_x);
        WALL_FIELD(rw_stopx);
        WALL_FIELD(rw_scale);
        WALL_FIELD(rw_scalestep);
        WALL_FIELD(rw_centerangle);
        WALL_FIELD(rw_offset);
        WALL_FIELD(rw_distance);
        WALL_FIELD(rw_midtexturemid);
        WALL_FIELD(rw_toptexturemid);
        WALL_FIELD(rw_bottomtexturemid);
        WALL_FIELD(topfrac);
        WALL_FIELD(topstep);
        WALL_FIELD(bottomfrac);
        WALL_FIELD(bottomstep);
        WALL_FIELD(pixhigh);
        WALL_FIELD(pixhighstep);
        WALL_FIELD(pixlow);
        WALL_FIELD(pixlowstep);
        WALL_FIELD(midtexture);
        WALL_FIELD(toptexture);
        WALL_FIELD(bottomtexture);
        WALL_FIELD(markfloor);
        WALL_FIELD(markceiling);
        WALL_FIELD(maskedtexture);
        WALL_FIELD(segtextured);
        WALL_FIELD(centery);
        WALL_FIELD(viewheight);
#undef WALL_FIELD
        for (uint32_t texture :
             {word(midtexture), word(toptexture), word(bottomtexture)})
            dump_texture(texture);
        array(walls_, "ceilingclip", stop - first,
              [&](unsigned i)
              {
                  return static_cast<int16_t>(
                      half(ceilingclip + (first + i) * 2));
              });
        array(walls_, "floorclip", stop - first,
              [&](unsigned i)
              {
                  return static_cast<int16_t>(
                      half(floorclip + (first + i) * 2));
              });
        if (word(segtextured))
            words(walls_, "walllights", word(walllights), 48);
        words(walls_, "xtoviewangle", xtoviewangle, 321);
        words(walls_, "ylookup", ylookup, 200);
        words(walls_, "columnofs", columnofs, 320, true);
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
            words(tables_, "finetangent", finetangent, 4096, true);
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
          demand_(path / "demand.bin", std::ios::binary),
          walls_(path / "walls.jsonl"), textures_(path / "wall_textures.jsonl"),
          sram_(sram), rom_(rom)
    {
        if (!events_ || !planes_ || !tables_ || !demand_ || !walls_ ||
            !textures_)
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

        const auto [go, registers] = core_signals(root, 0);
        const unsigned queued = TP0(queue_level);
        if (engine_active_ != bool(TP0(active)))
        {
            if (TP0(active))
            {
                engine_column_ = TP0(column);
                event("engine_begin", engine_column_);
            }
            else
                event("engine_end", engine_column_);
            engine_active_ = TP0(active);
        }
        if (TP0(enqueue))
        {
            if (TP0(column_go))
                event("column_scope", wall_open_ ? 1 : column_scope_);
            if (wall_open_ && TP0(column_go))
                event("wall_go", wall_run_, word(rw_x), wall_tier_);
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

        const auto reg = [&values = registers](int i)
        {
            return values[i - 1];
        };
        if (wall_open_ && wall_next_ && pc == wall_next_)
        {
            const bool from_draw = wall_next_ == wall_mid_draw + 4 ||
                                   wall_next_ == wall_top_draw + 4 ||
                                   wall_next_ == wall_bottom_draw + 4;
            event(from_draw ? "wall_draw_end" : "wall_get_end", wall_run_,
                  word(rw_x), wall_tier_);
            wall_next_ = 0;
        }
        switch (pc)
        {
        case wall_begin:
            wall_open_ = true;
            ++wall_run_;
            dump_wall();
            event("wall_begin", wall_run_);
            break;
        case wall_end:
            walls_ << ",\"end_cycle\":" << cycle_ << "}\n";
            event("wall_end", wall_run_);
            wall_open_ = false;
            break;
        case wall_x:
            event("wall_x", wall_run_, word(rw_x));
            break;
        case wall_math_begin:
            event("wall_math_begin", wall_run_, word(rw_x));
            break;
        case wall_math_split:
            event("wall_math_split", wall_run_, word(rw_x));
            break;
        case wall_math_end:
            event("wall_math_end", wall_run_, word(rw_x));
            break;
        case wall_mid_get:
        case wall_top_get:
        case wall_bottom_get:
            wall_tier_ = pc == wall_mid_get ? 1 : pc == wall_top_get ? 2 : 3;
            wall_texture_ = reg(3);
            wall_column_ = reg(4);
            wall_next_ = pc + 4;
            event("wall_get_begin", wall_run_, word(rw_x), wall_tier_,
                  wall_texture_, wall_column_);
            break;
        case wall_lookup_base:
            if (wall_open_)
            {
                const uint32_t mask =
                    word(word(texturewidthmask) + wall_texture_ * 4);
                const uint32_t lumps =
                    word(word(texturecolumnlump) + wall_texture_ * 4);
                const auto lump = static_cast<int16_t>(
                    half(lumps + 2 * (wall_column_ & mask)));
                event("wall_resource", wall_run_, word(rw_x), wall_tier_,
                      wall_texture_, lump > 0 ? lump : 0, reg(4),
                      lump > 0 ? word(word(lumpinfo) + 28 * lump + 16)
                               : word(word(texturecompositesize) +
                                      4 * wall_texture_));
            }
            break;
        case wall_lookup_cache:
            if (wall_open_)
            {
                const auto lump = word(lumpinfo) + 28 * reg(3);
                event("wall_patch_cache", wall_run_, word(rw_x), wall_tier_,
                      reg(3), word(lump + 20), word(lump + 16));
            }
            break;
        case wall_composite_build:
            if (wall_open_)
                event("wall_composite_build", wall_run_, word(rw_x), wall_tier_,
                      wall_texture_);
            break;
        case wall_mid_draw:
        case wall_top_draw:
        case wall_bottom_draw:
            wall_next_ = pc + 4;
            event("wall_draw_begin", wall_run_, word(rw_x), wall_tier_);
            break;
        case render_begin:
            event("render_begin");
            break;
        case render_end:
            event("render_end");
            break;
        case draw_planes_end:
            column_scope_ = 0;
            event("draw_planes_end");
            break;
        case sky_begin:
            column_scope_ = 2;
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
            event("lifetime_alloc_entry", reg(3), reg(4));
            if (wall_open_)
                event("wall_zone_alloc", wall_run_, reg(3), reg(4));
            if (visplane_)
                event("zone_alloc", plane_, reg(3), reg(4));
            break;
        case zone_free:
            event("lifetime_free_entry", reg(3));
            if (wall_open_)
                event("wall_zone_free", wall_run_, reg(3));
            if (visplane_)
                event("zone_free", plane_, reg(3));
            break;
        case texel_fence:
            event("texel_fence_begin");
            break;
        case fuzz_column:
        case fuzz_column_low:
        case translated_column:
        case translated_column_low:
        case cpu_column_low:
        case cpu_span_low:
        case video_erase:
        case view_border:
            event("cpu_framebuffer_begin", pc);
            break;
        case sprite_begin:
            column_scope_ = 4;
            break;
        case sprite_end:
        case masked_seg_end:
            column_scope_ = 0;
            break;
        case masked_seg_begin:
            column_scope_ = 3;
            break;
        case normal_begin:
            column_scope_ = 0;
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
        walls_.close();
        textures_.close();
        return demand_ && events_ && planes_ && tables_ && walls_ &&
               textures_ && !wall_open_ && !visplane_ && frame_ == 41;
    }
};
#undef TP0
#undef SPAN_CORE
