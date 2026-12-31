#include "../../sim/arty_game/clock_schedule.h"
#include <algorithm>
#include <cstdlib>

static void check(const std::vector<unsigned> &schedule, int c, int g, int m)
{
    auto count = [&](unsigned mask)
    {
        return std::count_if(schedule.begin(), schedule.end(),
                             [=](unsigned edges)
                             {
                                 return (edges & mask) == mask;
                             });
    };
    if (schedule.front() != 7 || schedule.back() || count(7) != 1 ||
        count(arty::cpu) != c || count(arty::graphics) != g ||
        count(arty::memory) != m)
        std::abort();
    for (std::size_t i = 1; i < schedule.size(); ++i)
        if (schedule[i] & schedule[i - 1])
            std::abort();
}

int main()
{
    check(arty::clock_schedule<65000000, 25, 12>(), 39, 15, 50);
    check(arty::clock_schedule<66600000, 25, 12>(), 999, 375, 1250);
}
