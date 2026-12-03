#include "Vrisc_doom_execute.h"
#include <cstdlib>
#include <iostream>

namespace
{
void require(bool condition, const char *message)
{
    if (!condition)
    {
        std::cerr << message << '\n';
        std::exit(1);
    }
}

void tick(Vrisc_doom_execute &dut)
{
    dut.clk = 0;
    dut.eval();
    dut.clk = 1;
    dut.eval();
    dut.clk = 0;
    dut.eval();
}
} // namespace

int main()
{
    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_execute dut(&context);
    dut.reset = 1;
    tick(dut);
    dut.reset = 0;
    dut.issue_valid = 1;
    dut.lhs = 7;
    dut.rhs = 5;
    dut.operation = 0;
    dut.select_ext = 0;
    dut.ext_supported = 1;
    dut.ext_ready = 0;
    dut.ext_done = 1;
    dut.ext_result = 99;
    dut.eval();
    require(dut.issue_ready && dut.result_valid && dut.result == 12 &&
                !dut.ext_valid && !dut.illegal,
            "Base ADD must ignore extension stall and unsolicited completion");
    tick(dut);

    for (unsigned op = 0; op < 16; ++op)
    {
        dut.operation = op;
        dut.select_ext = 0;
        dut.eval();
        require(dut.issue_ready && !dut.ext_valid &&
                    dut.illegal == (op >= 10) && dut.result_valid == (op < 10),
                "Base control legality must come from the base ALU");
        dut.select_ext = 1;
        dut.ext_supported = 0;
        dut.eval();
        require(dut.issue_ready && dut.illegal && !dut.result_valid &&
                    !dut.ext_valid,
                "Missing extension must report illegal without issuing or "
                "writing back");
    }
    dut.ext_done = 0;
    dut.ext_supported = 1;
    dut.operation = 0;
    dut.eval();
    require(dut.ext_valid && !dut.issue_ready && !dut.illegal &&
                !dut.result_valid,
            "Busy unit must backpressure issue");
    tick(dut);
    dut.ext_ready = 1;
    dut.eval();
    require(dut.ext_valid && dut.issue_ready && !dut.result_valid &&
                !dut.illegal,
            "Extension request acceptance");
    tick(dut);

    // New inputs while the old request is in flight must not launch more work.
    for (unsigned cycle = 0; cycle < 8; ++cycle)
    {
        dut.select_ext = cycle & 1;
        dut.lhs = cycle;
        dut.eval();
        require(!dut.issue_ready && !dut.ext_valid && !dut.result_valid &&
                    !dut.illegal,
                "Waiting for result");
        tick(dut);
    }
    dut.ext_done = 1;
    dut.ext_result = 35;
    dut.eval();
    require(dut.result_valid && dut.result == 35 && !dut.ext_valid &&
                !dut.issue_ready && !dut.illegal,
            "Return exactly the unit result");
    tick(dut);
    dut.issue_valid = 0;
    dut.eval();
    require(dut.issue_ready && !dut.ext_valid && !dut.result_valid &&
                !dut.illegal,
            "No duplicate completion");

    dut.issue_valid = 1;
    dut.ext_done = 0;
    tick(dut);
    require(!dut.issue_ready, "Second extension operation started");
    dut.reset = 1;
    dut.ext_done = 1;
    dut.eval();
    require(!dut.issue_ready && !dut.result_valid && !dut.ext_valid &&
                !dut.illegal,
            "Reset cancels work");
    tick(dut);
    dut.issue_valid = 0;
    dut.reset = 0;
    dut.eval();
    require(dut.issue_ready && !dut.result_valid, "Idle after reset");
    dut.final();
}
