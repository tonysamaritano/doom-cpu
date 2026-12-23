#include "../peripheral_test.h"
#include "Varty_a7.h"
#include <cstdint>

namespace
{
// The terminal sees the board pins. Derive its timing independently of the
// clock divider and UART parameters in the FPGA.
constexpr unsigned oscillator_mhz = 100;
constexpr unsigned bit_ticks =
    (oscillator_mhz * 1'000'000 + 115200 / 2) / 115200;
// The reset LED measures the internal clock independently of the UART. Allow
// one internal period for the phase of the first sample of the reset button.
constexpr unsigned release_ticks =
    ((1u << 17) + 2) * oscillator_mhz / TEST_CLOCK_MHZ;
constexpr unsigned period_ticks =
    (oscillator_mhz + TEST_CLOCK_MHZ - 1) / TEST_CLOCK_MHZ;
constexpr unsigned tx_seen = 2, halted = 4, reset = 8;

class Board
{
    VerilatedContext context;
    std::uint64_t elapsed_ticks = 0;

  public:
    Varty_a7 dut{&context};

    void run(unsigned ticks)
    {
        elapsed_ticks += ticks;
        while (ticks--)
        {
            dut.clk100 = 0;
            dut.eval();
            dut.clk100 = 1;
            dut.eval();
            check(!(dut.led & halted), "CPU halted");
        }
    }

    void held_reset(unsigned ticks)
    {
        while (ticks--)
        {
            run(1);
            check(dut.led == reset && dut.tx, "board not quiescent in reset");
        }
    }

    std::uint64_t expect_start(unsigned timeout = 10 * bit_ticks)
    {
        for (unsigned i = 0; i < timeout && dut.tx; ++i)
            run(1);
        check(!dut.tx, "timed out waiting for TX");
        const auto start = elapsed_ticks;
        run(bit_ticks / 2);
        check(!dut.tx, "short start bit");
        return start;
    }

    std::uint64_t expect(unsigned byte, unsigned timeout = 10 * bit_ticks)
    {
        const auto start = expect_start(timeout);
        unsigned received = 0;
        for (unsigned i = 0; i < 8; ++i)
        {
            run(bit_ticks);
            received |= dut.tx << i;
        }
        run(bit_ticks);
        check(dut.tx, "missing TX stop bit");
        check(received == byte, "unexpected UART byte");
        return start;
    }

    void idle()
    {
        for (unsigned i = 0; i < 12 * bit_ticks; ++i)
        {
            run(1);
            check(dut.tx, "extra TX frame");
            check(dut.led & tx_seen, "TX activity LED did not stay lit");
        }
    }

    void release_reset()
    {
        dut.reset_n = 1;
        run(64);
        held_reset(release_ticks - period_ticks - 64);
        for (unsigned i = 0; i < 2 * period_ticks && (dut.led & reset); ++i)
        {
            check(dut.tx && !(dut.led & tx_seen), "TX before reset release");
            run(1);
        }
        check(!(dut.led & reset), "reset did not release");
    }

    void boot()
    {
        release_reset();
        expect('O');
        expect('K');
        expect('\n');
        idle();
    }

    void send(unsigned byte)
    {
        dut.rx = 0;
        run(bit_ticks);
        for (unsigned i = 0; i < 8; ++i)
        {
            dut.rx = (byte >> i) & 1;
            run(bit_ticks);
        }
        // Listen immediately. The echo can begin during the stop bit.
        dut.rx = 1;
    }
};

void test_echo(Board &board)
{
    board.boot();
    board.send('?');
    board.expect('O');
    board.expect('K');
    board.expect('\n');
    board.idle();
    for (unsigned byte : {0xa5u, 0x3cu})
    {
        board.send(byte);
        board.expect(byte);
        board.idle();
    }
    board.send(0);
    board.expect_start();
    board.dut.reset_n = 0;
    board.run(64);
    // A held button must inhibit boot beyond the release delay.
    board.held_reset(release_ticks + period_ticks);
    board.boot();
    board.send(0xff);
    board.expect(0xff);
    board.idle();
}

constexpr unsigned width = 320, height = 200;

// Model the final SRAM contents in raster order, independently of the
// firmware's traversal order. The one-frame commands render frame zero.
unsigned expected_pixel(char mode, unsigned x, unsigned y, bool tp1)
{
    if (tp1)
    {
        const unsigned texel =
            mode == 'p' ? 13 * ((x * (y + 1)) & 63) + 17 * ((y + 1) & 63) + 29
                        : 11 * (x & 127) + 23 * (y & 127) + 31;
        return (7 * texel + 23) & 255;
    }
    if (mode == 'w')
        return x & 3;
    if (mode == 'b')
        return (y * width + x) & 255;
    const unsigned texel = (13 * (x + 3 * y) + 17) & 255;
    return texel < 32 ? 0 : (7 * texel + 23) & 255;
}

std::uint32_t frame_digest(char mode, bool tp1)
{
    std::uint32_t hash = 2166136261u;
    for (unsigned y = 0; y < height; ++y)
        for (unsigned x = 0; x < width; x += 4)
        {
            std::uint32_t word = 0;
            for (unsigned lane = 0; lane < 4; ++lane)
            {
                const unsigned index = expected_pixel(mode, x + lane, y, tp1);
                word |= index << (8 * lane);
            }
            hash = (hash ^ word) * 16777619u;
        }
    return hash;
}

void test_pixels(Board &board, bool tp1)
{
    constexpr unsigned timeout = 5'000'000 * oscillator_mhz / TEST_CLOCK_MHZ;
    board.dut.reset_n = 0;
    board.run(64);
    board.release_reset();
    board.run(12 * bit_ticks);
    check(!(board.dut.led & tx_seen), "unsolicited pixel ROM response");
    board.send('?');
    // UART holds the request while startup clears BSS and seeds textures.
    for (char byte : std::string_view(tp1 ? "TP1\n" : "PIX1\n"))
        board.expect(byte, timeout);
    board.idle();
    for (char mode : std::string_view(tp1 ? "pw" : "wsbc"))
    {
        board.send(mode);
        // Use the same edge on both markers. The digest and readback are
        // outside the timed interval. Pin timestamps resolve to 10 ns.
        const auto start = board.expect(mode, timeout);
        const auto ticks = board.expect('.', timeout) - start;
        board.expect(1);
        board.expect(0);
        const auto hash = frame_digest(mode, tp1);
        for (unsigned i = 0; i < 4; ++i)
            board.expect((hash >> (8 * i)) & 255, timeout);
        board.idle();
        const auto cycles =
            (ticks * TEST_CLOCK_MHZ + oscillator_mhz / 2) / oscillator_mhz;
        std::cout << mode << "  " << ticks << " oscillator ticks, " << cycles
                  << " cycles, " << double(cycles) / (width * height)
                  << " cycles/pixel\n";
    }
}
} // namespace

int main(int argc, char **argv)
{
    Board board;
    board.dut.rx = 1;
    if (argc == 1 && TEST_TP1)
        test_pixels(board, true);
    else if (argc == 1)
        test_echo(board);
    else if (!TEST_TP1 && argc == 2 && std::string_view(argv[1]) == "pixels")
        test_pixels(board, false);
    else
        check(false, "usage: arty_a7_test [pixels]");
    board.dut.final();
}
