#include "../peripheral_test.h"
#include "Vindexed_scanout.h"
#include "Vindexed_scanout___024root.h"
#include "verilated_cov.h"
#include <array>
#include <cstdint>

using Scanout = Vindexed_scanout;

static void start(Scanout &dut)
{
    check(dut.idle, "idle before launch");
    dut.launch = 1;
    tick(dut);
    dut.launch = 0;
    check(!dut.idle, "launch latched");
}

static void reset(Scanout &dut)
{
    dut.reset = 1;
    dut.eval();
    check(!dut.put && !dut.commit, "reset must cancel DMA");
    tick(dut);
    dut.reset = 0;
    check(dut.idle && !dut.frames, "empty after reset");
}

static void frame(Scanout &dut, unsigned number)
{
    start(dut);
    for (unsigned part = 0; part <= 50; ++part)
    {
        dut.space = 0;
        for (unsigned n = 0; n <= part; ++n)
        {
            tick(dut);
            check(!dut.idle && !dut.put && !dut.commit && !dut.read &&
                      !dut.palette_read,
                  "no slot, no transfer");
        }
        dut.space = 1;
        std::array<bool, 334> seen{};
        unsigned length = part == 50 ? 568 : 1336;
        unsigned words = 0, requests = 0;
        bool previous_read = false;
        for (unsigned cycles = 0; !dut.commit; ++cycles)
        {
            check(cycles < 1500 && dut.frames == number,
                  "bounded packet generation");
            bool request = dut.read || dut.palette_read;
            check(!request || !previous_read, "leave alternate reads for SPI");
            previous_read = request;
            if (dut.palette_read)
                check(part == 50 && dut.index == requests, "palette cursor");
            requests += request;
            if (dut.read)
                check(part < 50 && dut.word_address >= part * 320 &&
                          dut.word_address < (part + 1) * 320,
                      "snapshot cursor");
            if (dut.put)
            {
                unsigned a = dut.address;
                check(a < length / 4 && !seen[a],
                      "write each reserved word once");
                seen[a] = true;
                ++words;
                if (a == 10)
                {
                    // With a folded seed of 0xffff, zero samples and a
                    // zero ID, the first checksum is negative zero. IPv4
                    // reserves an all-zero field for unchecked datagrams.
                    unsigned sum = part + number;
                    unsigned expected = 65535 - sum;
                    unsigned actual =
                        ((dut.payload & 255) << 8) | ((dut.payload >> 8) & 255);
                    check(actual == expected,
                          "UDP checksum, including computed zero");
                }
            }
            tick(dut);
        }
        check(requests == (part == 50 ? 256 : 640), "one read per halfword");
        check(dut.length == length && words == length / 4 && !dut.put,
              "complete before commit");
        tick(dut);
    }
    check(dut.frames == number + 1 && dut.idle, "palette committed last");
}

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    VerilatedContext context;
    Scanout dut(&context);
    dut.configure = dut.launch = dut.space = dut.word = dut.pixel = 0;
    reset(dut);
    start(dut);
    tick(dut);
    reset(dut);
    dut.configure = 1;
    for (unsigned i = 0; i < 64; ++i)
    {
        dut.data = (i << 16) | (i % 32 == 20 ? 65535 : 0);
        tick(dut);
    }
    dut.configure = 0;
    dut.space = 1;
    start(dut);
    for (int i = 0; i < 99; ++i)
        tick(dut);
    reset(dut);
    // No legal traffic can enter an unassigned state. Inject one in
    // the model and verify recovery cannot publish a partial packet.
    dut.rootp->indexed_scanout__DOT__state = 15;
    dut.eval();
    check(!dut.put && !dut.commit, "invalid state must not publish");
    tick(dut);
    check(dut.idle && !dut.frames, "recover to idle");
    frame(dut, 0);
    // Maximal payload exercises the end-around carry without changing
    // the expected one's-complement sum.
    dut.word = UINT32_MAX;
    dut.pixel = UINT16_MAX;
    frame(dut, 1);
    context.coveragep()->write(argv[1]);
}
