#include "../peripheral_test.h"
#include "Vddr3_console.h"
#include <array>
#include <cstdint>

namespace
{
constexpr unsigned period = 16;
using Packet = std::array<uint8_t, 40>;

class Console
{
    VerilatedContext context;
    Vddr3_console dut{&context};
    unsigned starts = 0;

    void run(unsigned clocks)
    {
        while (clocks--)
        {
            tick(dut);
            starts += dut.start;
        }
    }

    void idle()
    {
        for (unsigned i = 0; i < 12 * period; ++i)
        {
            run(1);
            check(dut.tx, "unexpected UART output");
        }
    }

    void reset()
    {
        dut.rx = 1;
        dut.reset = 1;
        run(2);
        check(dut.tx && !dut.start, "console active in reset");
        dut.reset = 0;
        idle();
    }

    void send(unsigned byte)
    {
        dut.rx = 0;
        run(period);
        for (unsigned bit = 0; bit < 8; ++bit)
        {
            dut.rx = (byte >> bit) & 1;
            run(period);
        }
        // Leave RX high for the stop bit while watching for a reply.
        dut.rx = 1;
    }

    void command(unsigned byte, bool accepted)
    {
        const unsigned before = starts;
        send(byte);
        idle();
        check(starts == before + accepted, "wrong number of start pulses");
    }

    void expect(uint8_t byte)
    {
        for (unsigned i = 0; i < 10 * period && dut.tx; ++i)
            run(1);
        check(!dut.tx, "missing snapshot byte");
        run(period / 2);
        check(!dut.tx, "short start bit");
        unsigned value = 0;
        for (unsigned bit = 0; bit < 8; ++bit)
        {
            run(period);
            value |= dut.tx << bit;
        }
        run(period);
        check(dut.tx, "missing stop bit");
        check(value == byte, "incorrect snapshot byte");
    }

    void clear_status()
    {
        dut.phase = 0;
        dut.calibrated = 0;
        dut.debug_state = 23;
        dut.write_cycles = dut.read_cycles = dut.latency_cycles = 0;
        dut.fail_addr = 0;
        for (unsigned i = 0; i < 4; ++i)
            dut.fail_xor[i] = 0;
    }

    void snapshot(const Packet &packet)
    {
        const unsigned before = starts;
        send('?');
        expect(packet[0]);
        // All live status inputs may change before the payload is sent.
        clear_status();
        for (unsigned i = 1; i < packet.size(); ++i)
            expect(packet[i]);
        idle();
        check(starts == before, "query triggered a new run");
    }

  public:
    void test()
    {
        clear_status();
        reset();
        command('D', false);
        snapshot({'D', 'D', 'R', '1', 0, 23, 0, 0});
        dut.calibrated = 1;
        command('d', false);
        command('D', true);
        for (unsigned phase : {1u, 2u, 3u, 4u, 5u, 7u, 8u, 9u, 10u, 11u})
        {
            dut.phase = phase;
            command('D', false);
        }
        dut.phase = 7;
        dut.debug_state = 31;
        dut.write_cycles = 0x13121110;
        dut.read_cycles = 0x17161514;
        dut.latency_cycles = 0x1b1a1918;
        dut.fail_addr = 0x1e1d1c;
        dut.fail_xor[0] = 0x23222120;
        dut.fail_xor[1] = 0x27262524;
        dut.fail_xor[2] = 0x2b2a2928;
        dut.fail_xor[3] = 0xaf2e2d2c;
        snapshot({'D',  'D',  'R',  '1',  7,    31,   1,    1,    0x10, 0x11,
                  0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x1b,
                  0x1c, 0x1d, 0x1e, 0,    0x20, 0x21, 0x22, 0x23, 0x24, 0x25,
                  0x26, 0x27, 0x28, 0x29, 0x2a, 0x2b, 0x2c, 0x2d, 0x2e, 0xaf});
        dut.phase = 6;
        command('D', false);
        dut.calibrated = 1;
        command('D', true);
        snapshot({'D', 'D', 'R', '1', 6, 23, 1, 2});

        // Reset during transmission must drop the rest of the packet and
        // restore run ID zero.
        send('?');
        expect('D');
        reset();
        snapshot({'D', 'D', 'R', '1', 0, 23, 0, 0});

        dut.calibrated = 1;
        dut.phase = 6;
        for (unsigned i = 0; i < 255; ++i)
            command('D', true);
        snapshot({'D', 'D', 'R', '1', 6, 23, 1, 255});
        dut.calibrated = 1;
        dut.phase = 6;
        command('D', true);
        snapshot({'D', 'D', 'R', '1', 6, 23, 1, 0});
        dut.final();
    }
};
} // namespace

int main()
{
    Console console;
    console.test();
}
