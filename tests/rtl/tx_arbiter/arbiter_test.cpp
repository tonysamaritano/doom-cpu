#include "../peripheral_test.h"
#include "Vtx_mmio_arbiter.h"
#include "verilated_cov.h"
#include <random>

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    VerilatedContext context;
    Vtx_mmio_arbiter dut(&context);
    std::mt19937 rng(1729);
    constexpr bool fixed_response = FIXED_RESPONSE;
    bool cpu = false, dma = false, pending = false, owner = false;
    bool held = false, grant = false, prefer_dma = false;
    for (int i = 0; i < 10000; ++i)
    {
        dut.reset = i % 127 == 0;
        cpu = cpu || (rng() & 1);
        dma = dma || (rng() & 1);
        dut.cpu_valid = cpu;
        dut.dma_valid = dma;
        dut.bus_ready = rng() & 1;
        const bool response = pending && (fixed_response || (rng() & 1));
        dut.bus_rsp_valid = false;
        dut.eval();
        const bool bus_valid = dut.bus_valid;
        const bool cpu_ready = dut.cpu_ready;
        const bool dma_ready = dut.dma_ready;
        dut.bus_rsp_valid = response;
        dut.eval();
        check(bus_valid == dut.bus_valid && cpu_ready == dut.cpu_ready &&
                  dma_ready == dut.dma_ready,
              "same-cycle reply changed acceptance");
        if (!held)
            grant = dma && (!cpu || prefer_dma);
        bool offer = !dut.reset && (cpu || dma) && (fixed_response || !pending);
        check(dut.bus_valid == offer && (!offer || dut.select_dma == grant),
              "wrong or unstable grant");
        check(dut.cpu_rsp_valid == (!dut.reset && dut.bus_rsp_valid && !owner),
              "misrouted reply");
        bool accept = offer && dut.bus_ready;
        check((cpu && dut.cpu_ready) == (accept && !grant), "CPU acceptance");
        check((dma && dut.dma_ready) == (accept && grant), "DMA acceptance");
        if (dut.bus_rsp_valid)
            pending = false;
        if (accept)
        {
            pending = true;
            owner = grant;
            prefer_dma = !grant;
            if (grant)
                dma = false;
            else
                cpu = false;
        }
        held = offer && !accept;
        if (dut.reset)
            cpu = dma = pending = held = prefer_dma = false;
        tick(dut);
    }
    context.coveragep()->write(argv[1]);
}
