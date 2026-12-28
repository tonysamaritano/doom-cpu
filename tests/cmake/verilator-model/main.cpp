#include "Vfixture.h"
#include <cstdio>
#include <initializer_list>

int main()
{
    Vfixture model;
    for (unsigned input : {3u, 5u})
    {
        model.n = input;
        model.clk = 0;
        model.eval();
        model.clk = 1;
        model.eval();
    }
    std::printf("%u\n", model.q);
    model.final();
}
