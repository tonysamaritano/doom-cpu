#pragma once
#include <numeric>
#include <vector>

namespace arty
{
enum Clock
{
    cpu = 1,
    graphics = 2,
    memory = 4,
};

// Preserve fractional MHz and coincident edges. Use a common multiple of
// the clock rates and the ns time base of the DDR clock.
// Only rising edges clock logic here. A falling edge may share an eval
// with the next domain unless the same clock must rise twice in a row.
template <unsigned CpuHz, unsigned GraphicsMHz, unsigned MemoryNs>
std::vector<unsigned> clock_schedule()
{
    constexpr auto gfx_hz = GraphicsMHz * 1'000'000ULL;
    constexpr auto ticks = std::lcm(std::lcm(CpuHz, gfx_hz), 1'000'000'000ULL);
    constexpr unsigned c = ticks / CpuHz, g = ticks / gfx_hz;
    constexpr unsigned m = (ticks / 1'000'000'000) * MemoryNs;
    constexpr unsigned repeat = std::lcm(std::lcm(c, g), m);
    std::vector<unsigned> result;
    for (unsigned t = 0; t < repeat; ++t)
    {
        unsigned edges = (t % c == 0 ? cpu : 0) | (t % g == 0 ? graphics : 0) |
                         (t % m == 0 ? memory : 0);
        if (!edges)
            continue;
        if (!result.empty() && (edges & result.back()))
            result.push_back(0);
        result.push_back(edges);
    }
    result.push_back(0);
    return result;
}
} // namespace arty
