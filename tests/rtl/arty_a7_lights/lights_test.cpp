#include "../peripheral_test.h"
#include "Varty_a7_lights.h"

int main()
{
    VerilatedContext context;
    context.threads(1);
    Varty_a7_lights dut(&context);
    auto clock = [&]
    {
        dut.clk100 = 0;
        dut.eval();
        dut.clk100 = 1;
        dut.eval();
    };
    auto loopback = [&]
    {
        for (unsigned level : {0u, 1u, 0u})
        {
            dut.rx = level;
            dut.eval();
            check(dut.tx == level, "UART loopback needs to be combinational");
        }
    };

    dut.reset_n = 1;
    clock();
    clock();
    loopback();
    // Test the real divider through one complete wrap and into LD5.
    for (unsigned step : {1u, 2u, 4u, 8u, 1u})
        for (unsigned i = 0; i < (1u << 24); ++i)
        {
            check(dut.led == step, "incorrect LED sequence or step duration");
            clock();
        }
    check(dut.led == 2, "expected LD5 before reset");
    dut.reset_n = 0;
    clock();
    check(dut.led == 2, "reset bypassed the synchronizer");
    for (unsigned i = 0; i < 10; ++i)
    {
        clock();
        check(dut.led == 15, "reset should light all four LEDs");
    }
    loopback();
    dut.reset_n = 1;
    clock();
    check(dut.led == 15, "early reset release");
    clock();
    check(dut.led == 1, "reset did not restart at LD4");
    dut.final();
}
