#include "../peripheral_test.h"
#include "Vsram_arbiter.h"
#include "verilated_cov.h"
#include <random>

namespace
{
constexpr unsigned requesters = 3;
constexpr unsigned request_combinations = 1 << requesters;

class ArbiterTest
{
  public:
    ArbiterTest() : dut(&context), random(1729)
    {
    }

    void cycle(bool reset, unsigned requests, unsigned writes)
    {
        dut.clk = 0;
        dut.reset = reset;
        dut.req_valid = requests;
        dut.req_write = writes;
        dut.req_mask = random() & ((1 << (4 * requesters)) - 1);
        for (unsigned i = 0; i < requesters; ++i)
        {
            dut.req_addr[i] = random();
            dut.req_data[i] = random();
        }
        dut.ram_rsp_data = random();

        unsigned ready = 0;
        unsigned owner = 0;
        for (unsigned i = 0; i < requesters && !reset; ++i)
        {
            ready |= 1 << i;
            if (requests & (1 << i))
            {
                owner = 1 << i;
                break;
            }
        }

        for (bool response : {false, true})
        {
            dut.ram_rsp_valid = response;
            dut.eval();
            check(dut.req_ready == ready, "fixed priority readiness");
            check(dut.ram_req_valid == (owner != 0), "SRAM request valid");
            for (unsigned i = 0; i < requesters; ++i)
            {
                if (owner != (1 << i))
                    continue;
                check(dut.ram_req_write == ((writes >> i) & 1),
                      "selected operation");
                check(dut.ram_req_addr == dut.req_addr[i], "selected address");
                check(dut.ram_req_data == dut.req_data[i],
                      "selected write data");
                check(dut.ram_req_mask == ((dut.req_mask >> (4 * i)) & 15),
                      "selected mask");
            }
            check(dut.rsp_valid == (!reset && response ? previous_owner : 0),
                  "response must go to the previous acceptance");
            check(dut.rsp_data == dut.ram_rsp_data, "response data");
        }

        // Advance with the real one-cycle SRAM response.
        dut.ram_rsp_valid = !reset && previous_owner != 0;
        tick(dut);
        previous_owner = owner;
    }

    void write_coverage(const char *path)
    {
        context.coveragep()->write(path);
    }

  private:
    VerilatedContext context;
    Vsram_arbiter dut;
    std::mt19937 random;
    unsigned previous_owner = 0;
};
} // namespace

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    ArbiterTest test;
    test.cycle(true, 0, 0);
    for (unsigned before = 0; before < request_combinations; ++before)
    {
        for (unsigned after = 0; after < request_combinations; ++after)
        {
            for (unsigned writes = 0; writes < request_combinations; ++writes)
            {
                test.cycle(false, before, writes);
                test.cycle(false, after, writes);
                test.cycle(true, after, writes);
            }
        }
    }
    test.write_coverage(argv[1]);
}
