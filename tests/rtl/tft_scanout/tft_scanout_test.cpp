#include "../peripheral_test.h"
#include "Vtft_scanout.h"
#include "verilated_cov.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <vector>

using Panel = Vtft_scanout;

static void reset(Panel &dut)
{
    dut.reset = 1;
    dut.eval();
    check(!dut.read, "reset cancels memory traffic");
    tick(dut);
    dut.reset = 0;
    check(!dut.busy && !dut.initialized && !dut.reset_n && dut.cs_n && dut.wr_n,
          "reset must deselect and reset the panel");
}

static void start(Panel &dut)
{
    check(!dut.busy, "launch only while idle");
    dut.launch = 1;
    tick(dut);
    dut.launch = 0;
    check(dut.busy, "launch must be latched");
}

static uint16_t bars(unsigned x, unsigned y)
{
    if (x < 27 || x >= 453)
        return 0;
    x -= 27;
    if (x < 16 && y < 16)
        return x >= 4 && x < 12 && y >= 4 && y < 12 ? 0xffff : 0;
    constexpr std::array edges = {53u, 107u, 160u, 213u, 266u, 319u, 373u};
    constexpr std::array colors = {0xffff, 0xffe0, 0x07ff, 0x07e0,
                                   0xf81f, 0xf800, 0x001f, 0x0000};
    return colors[std::upper_bound(edges.begin(), edges.end(), x) -
                  edges.begin()];
}

static unsigned source(unsigned pixel)
{
    return pixel / 426 * 200 / 320 * 320 + pixel % 426 * 320 / 426;
}

static uint8_t index_at(unsigned address)
{
    return (address * 73 + address / 320 * 19 + 31) & 255;
}

static uint16_t palette(unsigned index)
{
    return (index << 8) | (index ^ 0x5a);
}

// Independent pin-level oracle. Bit 8 is D/C. Delays are scaled to
// 65 clocks/ms in this target. The byte cadence is never accelerated.
static void frame(Panel &dut, unsigned contention)
{
    const bool boot = !dut.initialized;
    const unsigned pixels = (boot ? 480 : 426) * 320;
    std::vector<unsigned> commands;
    if (boot)
    {
        commands = {0x11, 0x3a, 0x155, 0x36, 0x128};
        // HSD 3.5-inch gamma curves, sent only after a panel reset.
        commands.insert(commands.end(),
                        {0xe0,  0x10f, 0x11f, 0x11c, 0x10c, 0x10f, 0x108,
                         0x148, 0x198, 0x137, 0x10a, 0x113, 0x104, 0x111,
                         0x10d, 0x100, 0xe1,  0x10f, 0x132, 0x12e, 0x10b,
                         0x10d, 0x105, 0x147, 0x175, 0x137, 0x106, 0x110,
                         0x103, 0x124, 0x120, 0x100});
    }
    commands.insert(commands.end(), {0x2a, 0x100, boot ? 0x100u : 0x11bu, 0x101,
                                     boot ? 0x1dfu : 0x1c4u, 0x2b, 0x100, 0x100,
                                     0x101, 0x13f, 0x2c});
    unsigned cycles = 0, reads = 0, bytes = 0, released = 0, falling = 0,
             rising = 0, stable = 0, hold = 0;
    start(dut);
    while (dut.busy)
    {
        ++cycles;
        check(cycles < 6000000, "scanout failed to finish");
        // Ethernet can reserve every other cycle. Longer stalls also
        // force the panel to pause within a row waiting for a pixel.
        dut.grant = contention == 0 ||
                    (contention == 1 ? (cycles & 1)
                                     : (cycles % 5 != 1 && cycles % 89 >= 27));
        dut.eval();
        const bool read = dut.read;
        const unsigned address = dut.word_address;
        const unsigned index = dut.index;
        const bool high = dut.wr_n, deselected = dut.cs_n;
        const unsigned pins = dut.dc * 256 + dut.data;
        tick(dut);
        // Both memories have a synchronous output. Poison a response
        // if another client held the port at the preceding clock edge.
        dut.word = 0xdeadbeef;
        if (read)
        {
            check(!boot && dut.grant && reads < pixels &&
                      address == source(reads++) / 4,
                  "unexpected snapshot read");
            dut.word = 0;
            for (unsigned i = 0; i < 4; ++i)
                dut.word |= uint32_t(index_at(address * 4 + i)) << (8 * i);
        }
        dut.pixel = dut.grant ? palette(index) : 0xbad;
        if (!dut.reset_n)
            check(boot && dut.wr_n && dut.cs_n, "pins active in reset");
        else if (!released)
        {
            released = cycles;
            check(!boot || released >= 20 * 65, "short hardware reset");
        }
        // Give commands, arguments and the turn to pixel data at least
        // 500 ns per phase. Pixel payloads still use the six-clock bus.
        const bool control =
            bytes <= commands.size() || bytes == commands.size() + 2 * pixels;
        const unsigned width = control ? 33 : 2;
        if (pins != dut.dc * 256u + dut.data || deselected != dut.cs_n)
        {
            check(high && dut.wr_n && (!rising || cycles - rising >= hold),
                  "data, D/C and select hold");
            stable = cycles;
        }
        if (!dut.wr_n)
            check(!dut.cs_n && dut.reset_n, "write while deselected");
        if (high && !dut.wr_n)
        {
            check(cycles - stable >= width &&
                      (!rising || cycles - rising >= hold + width),
                  "setup and WR high time");
            falling = cycles;
        }
        if (high || !dut.wr_n)
            continue;
        check(!dut.cs_n && cycles - falling == width, "write pulse");
        hold = width;
        if (boot && bytes < 2)
            check(cycles - (bytes ? rising : released) >= 150 * 65,
                  "reset or sleep-out recovery too short");
        rising = cycles;
        if (bytes < commands.size())
            check(pins == commands[bytes], "initialization or address window");
        else
        {
            const unsigned offset = bytes - commands.size();
            const unsigned p = offset / 2;
            if (p == pixels)
                check(boot && pins == 0x29, "display on after startup fill");
            else
            {
                const uint16_t expected = boot ? bars(p % 480, p / 480)
                                               : palette(index_at(source(p)));
                const unsigned byte =
                    offset % 2 ? expected & 255 : expected >> 8;
                check(p < pixels && pins == 256 + byte, "wrong RGB565 byte");
            }
        }
        ++bytes;
    }
    check(dut.initialized && dut.cs_n && dut.wr_n && cycles - rising >= hold,
          "release CS after hold");
    check(bytes == commands.size() + 2 * pixels + boot &&
              reads == (boot ? 0 : pixels),
          "complete window and no extra reads");
    if (!boot && contention < 2)
        check(cycles < 65000000 / 35, "scanout exceeds the game tic");
    std::cout << pixels << " pixels, " << cycles << " clocks\n";
}

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    VerilatedContext context;
    Panel dut(&context);
    dut.launch = dut.word = dut.pixel = 0;
    dut.grant = 1;
    reset(dut);
    tick(dut);
    start(dut);
    tick(dut);
    reset(dut);
    // Reset during the first gamma curve. The next launch must replay both.
    start(dut);
    for (int n = 0; n < 30000 && (dut.wr_n || !dut.dc || dut.data != 0x98); ++n)
        tick(dut);
    check(!dut.wr_n && dut.dc && dut.data == 0x98, "interrupt gamma data");
    reset(dut);
    frame(dut, 0);
    frame(dut, 0);
    frame(dut, 1);
    frame(dut, 2);
    start(dut);
    // Interrupt the address command, then a pixel during a fresh scan.
    for (int n = 0; n < 150 && dut.wr_n; ++n)
        tick(dut);
    check(!dut.wr_n && !dut.dc && dut.data == 0x2a, "interrupt a command");
    reset(dut);
    frame(dut, 0);
    start(dut);
    unsigned pulses = 0;
    for (int n = 0; n < 2000 && pulses < 13; ++n)
    {
        const bool high = dut.wr_n;
        tick(dut);
        pulses += high && !dut.wr_n;
    }
    check(pulses == 13 && !dut.wr_n && dut.dc, "interrupt a pixel transfer");
    reset(dut);
    frame(dut, 0);
    context.coveragep()->write(argv[1]);
}
