#include "../peripheral_test.h"
#include "Vinput_levels.h"
#include "verilated_cov.h"
#include <cstdint>

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    VerilatedContext context;
    Vinput_levels dut(&context);
    uint32_t previous = 0, sample = 0;
    bool pending = false;
    auto cycle = [&](uint32_t pins, bool valid = true, bool write = false,
                     unsigned mask = 15)
    {
        dut.pins = pins;
        dut.req_valid = valid;
        dut.req_write = write;
        dut.req_mask = mask;
        dut.eval();
        check(dut.req_ready == !dut.reset, "request readiness");
        check(dut.rsp_valid == (pending && !dut.reset), "reply lifetime");
        tick(dut);
        pending = valid && !dut.reset;
        const bool legal = !write && mask == 15;
        check(dut.rsp_valid == pending, "one reply per accepted request");
        check(dut.rsp_fault == (pending && !legal), "read-only full word");
        if (pending && legal)
            check(dut.rsp_data == sample, "expected pins from two edges ago");
        sample = dut.reset ? 0 : previous;
        previous = dut.reset ? 0 : pins;
    };

    dut.reset = 1;
    cycle(UINT32_MAX);
    dut.reset = 0;
    for (unsigned i = 0; i < 4; ++i)
        cycle(UINT32_MAX);
    for (unsigned bit = 0; bit < 32; ++bit)
        cycle(uint32_t{1} << bit);
    for (unsigned mask = 0; mask < 16; ++mask)
    {
        cycle(0, true, true, mask);
        cycle(UINT32_MAX, true, false, mask);
        cycle(0x55555555, false);
        cycle(0);
        cycle(UINT32_MAX);
    }
    dut.reset = 1;
    cycle(UINT32_MAX);
    dut.reset = 0;
    cycle(0);
    cycle(0);
    context.coveragep()->write(argv[1]);
}
