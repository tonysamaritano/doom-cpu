#pragma once

#include <cstdlib>
#include <iostream>
#include <string_view>

inline void check(bool condition, std::string_view message)
{
    if (!condition)
    {
        std::cerr << message << '\n';
        std::exit(EXIT_FAILURE);
    }
}

template <class Model> void tick(Model &model)
{
    model.clk = 0;
    model.eval();
    model.clk = 1;
    model.eval();
}
