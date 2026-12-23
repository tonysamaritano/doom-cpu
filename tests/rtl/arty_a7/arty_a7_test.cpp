#include "../peripheral_test.h"
#include "Varty_a7.h"

namespace
{
// The terminal sees the board pins. Derive its timing independently of the
// clock divider and UART parameters in the FPGA.
constexpr unsigned clock_hz = 100'000'000;
constexpr unsigned bit_ticks = (clock_hz + 115200 / 2) / 115200;
constexpr unsigned ms = clock_hz / 1000;
constexpr unsigned tx_seen = 2, halted = 4, reset = 8;

class Board
{
    VerilatedContext context;

  public:
    Varty_a7 dut{&context};

    void run(unsigned ticks)
    {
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

    void expect_start()
    {
        for (unsigned i = 0; i < 10 * bit_ticks && dut.tx; ++i)
            run(1);
        check(!dut.tx, "timed out waiting for TX");
        run(bit_ticks / 2);
        check(!dut.tx, "short start bit");
    }

    void expect(unsigned byte)
    {
        expect_start();
        unsigned received = 0;
        for (unsigned i = 0; i < 8; ++i)
        {
            run(bit_ticks);
            received |= dut.tx << i;
        }
        run(bit_ticks);
        check(dut.tx, "missing TX stop bit");
        check(received == byte, "unexpected UART byte");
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

    void boot()
    {
        dut.reset_n = 1;
        run(64);
        held_reset(4 * ms);
        for (unsigned i = 0; i < 3 * ms && (dut.led & reset); ++i)
        {
            check(dut.tx && !(dut.led & tx_seen), "TX before reset release");
            run(1);
        }
        check(!(dut.led & reset), "reset did not release");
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
} // namespace

int main()
{
    Board board;
    board.dut.rx = 1;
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
    board.held_reset(6 * ms);
    board.boot();
    board.send(0xff);
    board.expect(0xff);
    board.idle();
    board.dut.final();
}
