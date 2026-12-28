#include "../peripheral_test.h"
#include "../risc_doom/core/instructions.h"
#include "Virq_timer.h"
#include "Vrisc_doom_core.h"
#include "irq_timer_regs.h"

namespace
{
// Exercise the fastest legal bus, with no extra reply register. The four
// device inputs drop on the edge accepting their last read or write.
enum Line
{
    timer,
    uart_rx,
    uart_tx,
    uart_error,
    ethernet_rx
};

void trial(VerilatedContext &context, Line line, bool concurrent)
{
    using namespace rd32;
    Vrisc_doom_core cpu(&context, "cpu");
    Virq_timer device(&context, "timer");
    const bool deadline = line == timer;
    const bool read = line == uart_rx;
    const unsigned offset = deadline ? IRQ_TIMER_COMPARE_HI : 0;
    const uint32_t ack = read ? load(2, 0, 0, offset) : store(2, 0, 2, offset);
    auto instruction = [&](uint32_t pc) -> uint32_t
    {
        switch (pc)
        {
        case 0:
            return addi(1, 0, 1);
        case 4:
            return addi(2, 0, -1);
        case 8:
            return csrw(interrupt_enable, 1);
        case 12:
            return concurrent ? ack : jal(0, 0);
        case 16:
            return jal(0, 0);
        case 0x100:
            return csrr(3, trap_cause);
        case 0x104:
            return ack;
        case 0x108:
            return tret;
        default:
            return 0;
        }
    };

    cpu.reset = 1;
    tick(cpu);
    device.reset = 1;
    tick(device);
    device.reset = device.sources = 0;
    device.req_valid = device.req_write = 1;
    device.req_mask = 15;
    auto configure = [&](unsigned word, uint32_t value)
    {
        device.req_word = word / 4;
        device.req_data = value;
        tick(device);
        check(device.rsp_valid && !device.rsp_fault, "timer setup");
    };
    constexpr unsigned at = 65;
    configure(IRQ_TIMER_COMPARE_LO, at - 1);
    configure(IRQ_TIMER_COMPARE_HI, 0);
    configure(IRQ_TIMER_ENABLE, 1u << line);

    cpu.reset = cpu.imem_rsp_valid = 0;
    cpu.imem_req_ready = cpu.dmem_req_can_fault = 1;
    cpu.dmem_rsp_data = 0;
    unsigned acks = 0, traps = 0, resumed = 0;
    bool reply = false, stalled = false;
    for (unsigned t = 3; t != 200; ++t)
    {
        device.clk = cpu.clk = 0;
        device.req_valid = 0;
        device.sources = !deadline && t >= at && !acks ? (1u << line) >> 1 : 0;
        device.eval();
        cpu.irq_external = device.irq;
        // Arrange for an acknowledgement already in flight when the event
        // arrives. A late deassertion would trap at its first WB boundary.
        cpu.dmem_req_ready = t >= at;
        cpu.dmem_rsp_valid = deadline ? t > 3 && device.rsp_valid : reply;
        cpu.dmem_rsp_fault = deadline && device.rsp_fault;
        cpu.eval();
        const bool fetch = cpu.imem_req_valid;
        const auto word = instruction(cpu.imem_req_addr);
        stalled |= cpu.dmem_req_valid && !cpu.dmem_req_ready;
        const bool take = cpu.dmem_req_valid && cpu.dmem_req_ready;
        if (take)
        {
            check(cpu.dmem_req_write != read && cpu.dmem_req_addr == offset &&
                      cpu.dmem_req_mask == 15,
                  "acknowledgement request");
            if (concurrent && !acks)
                check(stalled && t == at,
                      "expected one coincident acknowledgement");
            ++acks;
            device.req_valid = deadline;
            device.req_word = cpu.dmem_req_addr / 4;
            device.req_write = cpu.dmem_req_write;
            device.req_data = cpu.dmem_req_data;
        }
        check(!cpu.halted, "unexpected CPU halt");
        if (cpu.retire_valid && cpu.retire_pc == 0x100)
        {
            check(!concurrent,
                  "stale interrupt after in-flight acknowledgement");
            check(cpu.wb_write && cpu.wb_data == external_interrupt,
                  "trap cause");
            ++traps;
        }
        if (acks && cpu.retire_valid && cpu.retire_pc == (concurrent ? 16 : 12))
            ++resumed;
        tick(device);
        tick(cpu);
        cpu.imem_rsp_valid = fetch;
        cpu.imem_rsp_data = word;
        reply = take;
    }
    check(acks == 1 && traps == unsigned(!concurrent) && resumed,
          "expected one acknowledgement and forward progress");
}
} // namespace

int main()
{
    VerilatedContext context;
    for (auto source : {timer, uart_rx, uart_tx, uart_error, ethernet_rx})
    {
        trial(context, source, false);
        trial(context, source, true);
    }
}
