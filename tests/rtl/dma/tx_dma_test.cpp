#include "../peripheral_test.h"
#include "Vtx_dma.h"
#include "verilated_cov.h"
#include <cstdint>
#include <random>

constexpr uint32_t base = 0x10000000, limit = base + 512 * 1024;
constexpr uint32_t target = 0x40000010;

static uint8_t memory_byte(uint32_t address)
{
    return static_cast<uint8_t>((address * 31) ^ (address >> 7));
}

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    VerilatedContext context;
    Vtx_dma dma(&context);
    std::mt19937 rng(4291);
    auto reset = [&]()
    {
        dma.reset = 1;
        dma.req_valid = dma.read_ready = dma.tx_ready = dma.read_rsp_valid = 0;
        tick(dma);
        check(!dma.read_valid && !dma.tx_valid && !dma.rsp_valid && !dma.irq,
              "reset cancels all offers");
        dma.reset = 0;
    };
    reset();
    auto reg =
        [&](bool write, unsigned index, uint32_t value = 0, unsigned mask = 15)
    {
        dma.req_valid = 1;
        dma.req_word = index;
        dma.req_write = write;
        dma.req_data = value;
        dma.req_mask = mask;
        tick(dma);
        check(dma.rsp_valid, "missing register response");
        dma.req_valid = 0;
        return dma.rsp_data;
    };
    auto start =
        [&](uint32_t address, uint32_t count, bool mapped, unsigned command = 1)
    {
        reg(true, 0, address);
        reg(true, 1, target);
        reg(true, 2, count);
        dma.destination_valid = mapped;
        reg(true, 3, command);
    };
    start(base + 1, 2, true, 3);
    check(reg(false, 3) == 4 && !dma.read_valid, "unaligned pixel");
    start(base, 1, true, 3);
    check(reg(false, 3) == 4 && !dma.read_valid, "partial pixel");
    start(base, 0, true, 5);
    check(reg(false, 3) == 4 && !dma.read_valid, "unknown direction");
    start(base, 4, true, 5);
    check(reg(false, 3) == 4 && !dma.read_valid, "unknown transfer command");
    start(limit - 1, 2, true);
    check(reg(false, 3) == 4 && !dma.read_valid, "crossed SRAM end");
    start(base - 1, 1, true);
    check(reg(false, 3) == 4, "source outside SRAM");
    start(base, UINT32_MAX, true);
    check(reg(false, 3) == 4, "wrapped source range");
    start(base, 1, false);
    check(reg(false, 3) == 4 && dma.irq, "unmapped destination interrupt");
    reg(true, 3, 4, 2);
    reg(true, 3, 6);
    check(reg(false, 3) == 4 && dma.irq, "invalid ACK cleared the error");
    reg(true, 3, 4, 1);
    check(reg(false, 3) == 0 && !dma.irq, "ACK did not clear the error");
    start(0xffffffff, 0, false);
    check(reg(false, 3) == 2 && dma.irq && !dma.tx_valid && !dma.read_valid,
          "empty transfer");
    reg(true, 0, base, 2);
    reg(true, 1, 0, 4);
    reg(true, 2, 128, 1);
    reg(true, 3, 1, 2);
    reg(true, 3, 0);
    check(reg(false, 0) == UINT32_MAX && reg(false, 1) == target &&
              reg(false, 2) == 0,
          "masked or reserved programming changed descriptor");

    start(base, 1, true);
    check(reg(false, 3) == 1 && !dma.irq, "START retained the prior result");
    reg(true, 3, 4, 1);
    check(reg(false, 3) == 1 && !dma.irq, "ACK changed the busy channel");
    dma.read_ready = 1;
    tick(dma);
    dma.read_ready = 0;
    dma.read_rsp_valid = 1;
    tick(dma);
    dma.read_rsp_valid = 0;
    check(dma.tx_valid && !dma.irq, "interrupt before final byte acceptance");
    dma.tx_ready = 1;
    reg(true, 3, 4, 1);
    dma.tx_ready = 0;
    check(reg(false, 3) == 2 && dma.irq, "ACK took priority over completion");
    check(reg(false, 3) == 2 && dma.irq, "status read acknowledged completion");
    reg(true, 3, 0xab000004);
    check(reg(false, 3) == 0 && !dma.irq, "ACK did not clear completion");

    auto transfer = [&](uint32_t address, unsigned length, bool swap = false)
    {
        start(address, length, true, swap ? 3 : 1);
        check(reg(false, 3) == 1, "missing busy status");
        reg(true, 2, 0); // Ignore attempts to reprogram an active channel.
        reg(true, 3, 1);
        uint32_t next_word = address & ~3u;
        uint32_t data = 0;
        unsigned sent = 0;
        bool pending = false;
        for (unsigned cycles = 0; sent < length; ++cycles)
        {
            check(cycles < 100 + length * 50, "DMA timeout");
            dma.read_ready = rng() & 1;
            dma.tx_ready = rng() & 1;
            dma.read_rsp_valid = pending && (rng() & 1);
            dma.read_rsp_data = data;
            dma.eval();
            if (dma.read_valid)
            {
                check(!pending && dma.read_address == next_word,
                      "unexpected SRAM word request");
                if (dma.read_ready)
                {
                    data = 0;
                    for (unsigned lane = 0; lane < 4; ++lane)
                        data |= uint32_t(memory_byte(next_word + lane))
                                << (8 * lane);
                    next_word += 4;
                    pending = true;
                }
            }
            if (dma.read_rsp_valid)
                pending = false;
            if (dma.tx_valid)
            {
                check(dma.tx_data ==
                              memory_byte((address + sent) ^ unsigned(swap)) &&
                          dma.destination == target,
                      "incorrect byte, order, or destination during stall");
                if (dma.tx_ready)
                    ++sent;
            }
            tick(dma);
        }
        dma.read_ready = dma.read_rsp_valid = dma.tx_ready = 0;
        check(!pending && reg(false, 3) == 2 && dma.irq &&
                  reg(false, 0) == address + length && reg(false, 2) == 0 &&
                  !dma.tx_valid && !dma.read_valid,
              "completion state");
    };
    for (unsigned lane = 0; lane < 4; ++lane)
        for (unsigned count = 1; count <= 9; ++count)
            transfer(base + lane, count);
    transfer(base + 2, 12, true);
    transfer(limit - 2, 2, true);
    transfer(limit - 13, 13);
    transfer(base + 1, 320 * 200 * 2);
    reset();
    check(reg(false, 3) == 0 && !dma.irq, "reset retained the result");
    for (int stage = 0; stage < 3; ++stage)
    {
        start(base, 16, true);
        if (stage >= 1)
        {
            dma.read_ready = 1;
            tick(dma);
        }
        if (stage == 2)
        {
            dma.read_rsp_valid = 1;
            tick(dma);
        }
        reset();
        dma.read_rsp_valid = 1;
        tick(dma);
        dma.read_rsp_valid = 0;
        check(reg(false, 3) == 0 && !dma.tx_valid && !dma.read_valid,
              "stale work after reset");
    }
    context.coveragep()->write(argv[1]);
}
