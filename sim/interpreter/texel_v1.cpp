#include "machine.h"
#include "texel_pipeline_v1_regs.h"

#include <algorithm>

namespace rd
{
namespace
{
uint32_t fixed_product(uint32_t left, uint32_t right)
{
    const int64_t product =
        int64_t{static_cast<int32_t>(left)} * static_cast<int32_t>(right);
    return static_cast<uint32_t>(product >> 16);
}

uint32_t packed_uv(uint32_t x, uint32_t y)
{
    return ((x << 10) & 0xffff0000u) | ((y >> 6) & 0xffffu);
}
} // namespace

bool Bus::setup_range(uint64_t base, uint32_t bytes, uint32_t alignment) const
{
    return base >= profile.ram.base && base % alignment == 0 &&
           base + bytes <= uint64_t{profile.ram.base} + profile.ram.size;
}

bool Bus::store_texel_v1(uint32_t offset, uint32_t value)
{
    switch (offset)
    {
    case TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_BEGIN:
        wall_words = 0;
        wall_started = true;
        break;
    case TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_DATA:
        if (!wall_started || wall_words >= wall_context.size())
            texel_error = true;
        else
            wall_context[wall_words++] = value;
        break;
    case TEXEL_PIPELINE_V1_REG_WALL_GEOMETRY:
        wall_geometry = value;
        break;
    case TEXEL_PIPELINE_V1_REG_WALL_SCALE:
        wall_scale = value;
        break;
    case TEXEL_PIPELINE_V1_REG_WALL_GO:
        texel_error |= !draw_wall(value);
        break;
    case TEXEL_PIPELINE_V1_REG_PLANE_GO:
        texel_error |= !draw_plane(value);
        break;
    case TEXEL_PIPELINE_V1_REG_CONTROL:
        if (value == TEXEL_PIPELINE_V1_CONTROL_ROW_CACHE_CLEAR)
            for (auto &row : plane_rows)
                row.height = 0;
        else
            texel_error = true;
        break;
    default:
        return false;
    }
    return true;
}

bool Bus::draw_wall(uint32_t source)
{
    const auto &c = wall_context;
    const unsigned x = wall_geometry & 511;
    const unsigned lo =
        (wall_geometry >> TEXEL_PIPELINE_V1_WALL_YLO_SHIFT) & 255;
    const unsigned hi =
        (wall_geometry >> TEXEL_PIPELINE_V1_WALL_YHI_SHIFT) & 255;
    const unsigned tier =
        (wall_geometry >> TEXEL_PIPELINE_V1_WALL_TIER_SHIFT) & 3;
    const auto fb = c[TEXEL_PIPELINE_V1_WALL_FRAMEBUFFER];
    const auto center = c[TEXEL_PIPELINE_V1_WALL_CENTERY];
    const auto lights = c[TEXEL_PIPELINE_V1_WALL_LIGHTS];
    if (wall_words != c.size() || x >= 320 || hi >= 200 || lo > hi ||
        tier == 0 || center >= 200 || !wall_scale || !setup_range(fb, 64000) ||
        !setup_range(lights, 48 * 4, 4))
        return false;
    if (wall_geometry & (1u << TEXEL_PIPELINE_V1_WALL_RESIDENT_SHIFT))
    {
        const auto angles = c[TEXEL_PIPELINE_V1_WALL_XTOVIEWANGLE];
        const auto tangent = c[TEXEL_PIPELINE_V1_WALL_FINETANGENT];
        const auto width = 1u << (wall_geometry >>
                                  TEXEL_PIPELINE_V1_WALL_DIRECTORY_BITS_SHIFT);
        if (!setup_range(angles, 320 * 4, 4) ||
            !setup_range(tangent, 4096 * 4, 4) ||
            !setup_range(source, width * 4, 4))
            return false;
        const auto angle = (c[TEXEL_PIPELINE_V1_WALL_CENTERANGLE] +
                            load_ram(angles + x * 4, 4)) >>
                           19;
        if (angle >= 4096)
            return false;
        const auto distance = fixed_product(load_ram(tangent + angle * 4, 4),
                                            c[TEXEL_PIPELINE_V1_WALL_DISTANCE]);
        const auto column = (c[TEXEL_PIPELINE_V1_WALL_OFFSET] - distance) >> 16;
        source = load_ram(source + 4 * (column & (width - 1)), 4);
    }
    const auto light =
        load_ram(lights + std::min(wall_scale >> 12, 47u) * 4, 4);
    const auto step = UINT32_MAX / wall_scale;
    const auto position = c[TEXEL_PIPELINE_V1_WALL_MIDTEXTUREMID + tier - 1] +
                          (lo - center) * step;
    return draw_texels({fb + 320 * lo + x, hi - lo, position, step, source},
                       true, light);
}

bool Bus::draw_plane(uint32_t descriptor)
{
    std::array<uint32_t, TEXEL_PIPELINE_V1_PLANE_WORDS> p{};
    if (!setup_range(descriptor, p.size() * 4, 4))
        return false;
    for (unsigned i = 0; i < p.size(); ++i)
        p[i] = load_ram(descriptor + i * 4, 4);

    const auto range = p[TEXEL_PIPELINE_V1_PLANE_RANGE];
    const unsigned first = range & 511;
    const unsigned last = range >> TEXEL_PIPELINE_V1_PLANE_MAXX_SHIFT;
    const auto fb = p[TEXEL_PIPELINE_V1_PLANE_FRAMEBUFFER];
    const auto source = p[TEXEL_PIPELINE_V1_PLANE_SOURCE];
    const auto top = p[TEXEL_PIPELINE_V1_PLANE_TOP];
    const auto bottom = p[TEXEL_PIPELINE_V1_PLANE_BOTTOM];
    const auto slope = p[TEXEL_PIPELINE_V1_PLANE_YSLOPE];
    const auto scale = p[TEXEL_PIPELINE_V1_PLANE_DISTSCALE];
    const auto angles = p[TEXEL_PIPELINE_V1_PLANE_XTOVIEWANGLE];
    const auto sine = p[TEXEL_PIPELINE_V1_PLANE_FINESINE];
    const auto light = p[TEXEL_PIPELINE_V1_PLANE_LIGHT];
    const bool fixed = (light & TEXEL_PIPELINE_V1_PLANE_FIXED_LIGHT) != 0;
    if (last >= 320 || first > last || !setup_range(fb, 64000) ||
        !setup_range(source, 4096) ||
        !setup_range(uint64_t{top} + first, last - first + 1) ||
        !setup_range(uint64_t{bottom} + first, last - first + 1) ||
        !setup_range(slope, 200 * 4, 4) || !setup_range(scale, 320 * 4, 4) ||
        !setup_range(angles, 320 * 4, 4) || !setup_range(sine, 10240 * 4, 4) ||
        !(fixed ? setup_range(light & ~1u, 256, 256)
                : setup_range(light, 128 * 4, 4)))
        return false;

    std::array<unsigned, 200> starts{};
    auto close = [&](unsigned y, unsigned end)
    {
        auto &row = plane_rows[y];
        const unsigned x = starts[y];
        if (row.height != p[TEXEL_PIPELINE_V1_PLANE_HEIGHT])
        {
            row.height = p[TEXEL_PIPELINE_V1_PLANE_HEIGHT];
            row.distance =
                fixed_product(row.height, load_ram(slope + y * 4, 4));
            row.xstep = fixed_product(row.distance,
                                      p[TEXEL_PIPELINE_V1_PLANE_BASEXSCALE]);
            row.ystep = fixed_product(row.distance,
                                      p[TEXEL_PIPELINE_V1_PLANE_BASEYSCALE]);
        }
        const auto length =
            fixed_product(row.distance, load_ram(scale + x * 4, 4));
        const auto angle = (p[TEXEL_PIPELINE_V1_PLANE_VIEWANGLE] +
                            load_ram(angles + x * 4, 4)) >>
                           19;
        const auto u =
            p[TEXEL_PIPELINE_V1_PLANE_VIEWX] +
            fixed_product(load_ram(sine + 4 * (angle + 2048), 4), length);
        const auto v = 0u - p[TEXEL_PIPELINE_V1_PLANE_VIEWY] -
                       fixed_product(load_ram(sine + angle * 4, 4), length);
        const auto cmap =
            fixed ? light & ~1u
                  : load_ram(light + 4 * std::min(row.distance >> 20, 127u), 4);
        return draw_texels({fb + y * 320 + x, end - x, packed_uv(u, v),
                            packed_uv(row.xstep, row.ystep), source},
                           false, cmap);
    };
    int old_top = 255, old_bottom = -1;
    for (unsigned x = first; x <= last + 1; ++x)
    {
        const int new_top = x <= last ? load_ram(top + x, 1) : 255;
        const int new_bottom = x <= last ? load_ram(bottom + x, 1) : 0;
        // Even an empty column retains its top edge for Doom's closure order.
        if (new_top <= new_bottom && new_bottom >= 200)
            return false;
        int lo = old_top, hi = old_bottom;
        while (lo <= hi && lo < new_top)
            if (!close(lo++, x - 1))
                return false;
        while (hi >= lo && hi > new_bottom)
            if (!close(hi--, x - 1))
                return false;
        for (int y = new_top; y <= new_bottom; ++y)
            if (y < old_top || y > old_bottom)
                starts[y] = x;
        old_top = new_top;
        old_bottom = new_bottom;
    }
    return true;
}
} // namespace rd
