#include "../peripheral_test.h"
#include "Virq_timer.h"
#include "irq_timer_regs.h"
#include "verilated_cov.h"
#include <cstdint>
#include <random>

struct Timer
{
    uint64_t now = 0;
    uint64_t deadline = UINT64_MAX;
    uint32_t staged = UINT32_MAX;
    uint32_t mask = 0;
    bool due = false;
    bool interrupt = false;

    uint32_t pending(unsigned sources) const
    {
        return sources * 2 + due;
    }

    void cycle(Virq_timer &dut)
    {
        dut.eval();
        check(dut.req_ready == !dut.reset, "request readiness");
        if (dut.reset)
        {
            check(!dut.irq && !dut.rsp_valid,
                  "reset suppresses a pending reply and IRQ");
            *this = {};
            tick(dut);
            check(!dut.rsp_valid && !dut.irq, "request accepted during reset");
            return;
        }

        const auto levels = pending(dut.sources);
        check(dut.irq == interrupt, "interrupt changed between edges");
        interrupt = bool(levels & mask);
        const bool word = dut.req_valid && dut.req_mask == 15;
        bool legal = false;
        uint32_t data = 0;
        due = now >= deadline && deadline != UINT64_MAX;
        if (word && dut.req_write)
        {
            legal = true;
            switch (4 * dut.req_word)
            {
            case IRQ_TIMER_COMPARE_LO:
                staged = dut.req_data;
                break;
            case IRQ_TIMER_COMPARE_HI:
                deadline = (uint64_t(dut.req_data) << 32) | staged;
                due = false;
                break;
            case IRQ_TIMER_ENABLE:
                mask = dut.req_data & 15;
                break;
            default:
                legal = false;
            }
        }
        else if (word)
        {
            legal = true;
            switch (4 * dut.req_word)
            {
            case IRQ_TIMER_COUNT_LO:
                data = uint32_t(now);
                break;
            case IRQ_TIMER_COUNT_HI:
                data = uint32_t(now >> 32);
                break;
            case IRQ_TIMER_PENDING:
                data = levels;
                break;
            case IRQ_TIMER_ENABLE:
                data = mask;
                break;
            default:
                legal = false;
            }
        }
        ++now;
        tick(dut);
        check(dut.rsp_valid == dut.req_valid,
              "one response per accepted request");
        check(dut.rsp_fault == (dut.req_valid && !legal), "access fault");
        if (legal && !dut.req_write)
            check(dut.rsp_data == data, "read must return pre-edge state");
        check(dut.irq == interrupt, "previous enabled levels after edge");
    }
};

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    VerilatedContext context;
    Virq_timer dut(&context);
    Timer timer;
    auto store = [&](unsigned offset, uint32_t data)
    {
        dut.req_valid = dut.req_write = 1;
        dut.req_word = offset / 4;
        dut.req_mask = 15;
        dut.req_data = data;
        timer.cycle(dut);
    };
    auto idle = [&]()
    {
        dut.req_valid = 0;
        timer.cycle(dut);
    };

    dut.sources = 0;
    dut.reset = 1;
    store(IRQ_TIMER_ENABLE, 15);
    dut.reset = 0;
    timer.cycle(dut);
    store(IRQ_TIMER_COMPARE_LO, 4);
    store(IRQ_TIMER_COMPARE_HI, 0);
    idle();
    check(!dut.irq, "count just reached deadline");
    idle();
    check(!dut.irq && timer.due, "compare precedes the interrupt");
    idle();
    check(dut.irq, "interrupt must follow the comparison by one cycle");
    store(IRQ_TIMER_COMPARE_LO, 1);
    check(dut.irq, "staging must leave a due interrupt active");
    store(IRQ_TIMER_COMPARE_HI, 0);
    check(dut.irq, "commit clears the source before the interrupt");
    idle();
    check(!dut.irq, "acknowledgement must reach WB before a new trap");
    idle();
    check(dut.irq, "past deadline must retrigger");

    store(IRQ_TIMER_ENABLE, 0);
    dut.sources = 7;
    dut.req_write = 0;
    dut.req_word = IRQ_TIMER_PENDING / 4;
    timer.cycle(dut);
    check(!dut.irq && dut.rsp_data == 15, "mask must leave raw levels visible");
    store(IRQ_TIMER_ENABLE, UINT32_MAX);
    check(!dut.irq, "unmask is registered");
    idle();
    check(dut.irq, "unmask must expose existing levels");
    store(IRQ_TIMER_COMPARE_HI, 1);
    check(dut.irq, "other sources survive timer acknowledgment");
    dut.sources = 0;
    idle();
    check(!dut.irq, "upper half of deadline");
    store(IRQ_TIMER_COMPARE_HI, 0);
    idle();
    idle();
    check(dut.irq, "reuse staged low half");
    store(IRQ_TIMER_COMPARE_LO, UINT32_MAX);
    store(IRQ_TIMER_COMPARE_HI, UINT32_MAX);
    idle();
    check(!dut.irq, "disarm must clear a due timer");
    store(IRQ_TIMER_COMPARE_LO, 0);
    dut.reset = 1;
    timer.cycle(dut);
    dut.reset = 0;
    store(IRQ_TIMER_COMPARE_HI, 0);
    store(IRQ_TIMER_ENABLE, 1);
    check(!dut.irq, "reset discards staged low half");

    // All directions, lane selections and holes, with no idle cycle between
    // replies.
    for (unsigned request = 0; request < 256; ++request)
    {
        dut.req_write = request >> 7;
        dut.req_word = (request >> 4) & 7;
        dut.req_mask = request & 15;
        timer.cycle(dut);
    }
    std::mt19937 rng(1871);
    for (unsigned i = 0; i < 20000; ++i)
    {
        dut.reset = rng() % 197 == 0;
        dut.req_valid = rng() % 4 != 0;
        dut.req_write = rng() & 1;
        dut.req_word = rng() & 7;
        dut.req_mask = rng() & 1 ? 15 : rng() & 15;
        dut.req_data = rng() & 1 ? rng() : rng() % 32;
        dut.sources = rng() & 7;
        timer.cycle(dut);
    }
    context.coveragep()->write(argv[1]);
}
