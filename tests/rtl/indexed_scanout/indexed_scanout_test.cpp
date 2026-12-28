#include "../peripheral_test.h"
#include "Vindexed_scanout.h"
#include "Vindexed_scanout___024root.h"
#include "frame.hpp"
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

static void configure(Scanout &dut, unsigned seed)
{
    // Both the stripe and palette templates contribute a checksum seed.
    dut.configure = 1;
    for (unsigned i = 0; i < 64; ++i)
    {
        dut.data = (i << 16) | (i % 32 == 20 ? seed : 0);
        tick(dut);
    }
    dut.configure = 0;
}

static void frame(Scanout &dut, unsigned number, unsigned seed)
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
                    // All-zero and all-one samples are both neutral. Return
                    // negative zero since a zero field disables UDP checking.
                    unsigned expected = 65535 - (seed + part + number) % 65535;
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

// Decode packets with the host receiver. Late packets from an abandoned
// image must never fill holes in the next one, even within the same session.
static void link_loss(Scanout &dut)
{
    dut.configure = 1;
    for (unsigned base : {0u, 32u})
        for (unsigned field : {21u, 22u})
        {
            dut.data = ((base + field) << 16) | (field == 21 ? 0x4944 : 0x5831);
            tick(dut);
        }
    dut.configure = 0;
    for (unsigned stop = 0; stop <= STREAM_PALETTE; ++stop)
    {
        reset(dut);
        stream::Receiver receiver(0);
        std::array<uint8_t, 1336> late{};
        auto packet = [&](unsigned sequence, unsigned part)
        {
            std::array<uint8_t, 1336> bytes{};
            dut.space = 1;
            for (int cycles = 0; !dut.commit; ++cycles)
            {
                check(cycles < 1350, "grant must lead to commit");
                if (dut.put)
                {
                    check(dut.address < bytes.size() / 4,
                          "packet RAM overflow");
                    for (int i = 0; i < 4; ++i)
                        bytes[dut.address * 4 + i] = dut.payload >> (8 * i);
                }
                tick(dut);
            }
            auto *payload = bytes.data() + 42;
            check(stream_read32(payload + 8) == sequence &&
                      stream_read16(payload + 12) == part,
                  "wrong sequence after a stall");
            if (sequence == 0 && part + 1 == stop)
            {
                late = bytes;
                tick(dut);
                return;
            }
            const auto *frame = receiver.accept(payload, dut.length - 42);
            if (sequence && !part && stop)
                check(!receiver.accept(late.data() + 42, late.size() - 42),
                      "late packet completed a dropped frame");
            check((frame != nullptr) == (part == STREAM_PALETTE),
                  "receiver published a partial frame");
            if (frame)
                check(frame->pixels.front() == 0x55 &&
                          frame->pixels.back() == 0x55,
                      "stale stripe survived link loss");
            tick(dut);
        };
        auto hold = [&](unsigned clocks)
        {
            dut.space = 0;
            for (unsigned i = 0; i < clocks; ++i)
            {
                check(!dut.idle && !dut.put && !dut.commit && !dut.read &&
                          !dut.palette_read,
                      "invalid transfer without a reservation");
                tick(dut);
            }
        };
        dut.word = 0xaaaaaaaa;
        start(dut);
        for (unsigned part = 0; part < stop; ++part)
            packet(0, part);
        hold(1u << 18);
        check(dut.idle && !dut.frames,
              "lost link must release the snapshot without a completed frame");
        if (stop == 10)
        {
            start(dut);
            hold(1u << 18);
            check(dut.idle && !dut.frames,
                  "second failed picture must release the snapshot");
        }
        dut.word = 0x55555555;
        start(dut);
        for (unsigned part = 0; part <= STREAM_PALETTE; ++part)
        {
            if (part == stop)
                hold((1u << 18) - 1);
            packet(stop == 10 ? 2 : 1, part);
        }
        check(dut.idle && dut.frames == 1,
              "recovery must preserve the completion counter");
    }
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
    constexpr unsigned negative_zero = 0xffff;
    configure(dut, negative_zero);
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
    frame(dut, 0, negative_zero);
    // Maximal payload exercises the end-around carry without changing
    // the expected one's-complement sum.
    dut.word = UINT32_MAX;
    dut.pixel = UINT16_MAX;
    frame(dut, 1, negative_zero);
    // ID 2, part 0 folds to 0x7fff. Its checksum must be 0x8000.
    constexpr unsigned seed = 0x7ffd;
    configure(dut, seed);
    frame(dut, 2, seed);
    link_loss(dut);
    context.coveragep()->write(argv[1]);
}
