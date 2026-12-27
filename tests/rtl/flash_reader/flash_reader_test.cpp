#include "../peripheral_test.h"
#include "Vflash_reader.h"
#include "verilated_cov.h"
#include <cstdint>

namespace
{
// Each byte has one launch cycle followed by eight periods of four clocks.
// Derive expected MOSI and drive MISO at the pins, independently of the FSM.
constexpr unsigned cycles = 8 * (1 + 8 * 4) + 1;
void reset(Vflash_reader &dut)
{
    dut.reset = 1;
    dut.eval();
    check(!dut.req_ready && !dut.rsp_valid, "reset gates both handshakes");
    tick(dut);
    check(dut.cs_n && !dut.sclk && !dut.mosi, "reset releases serial flash");
    dut.reset = 0;
    dut.eval();
    check(dut.req_ready && !dut.rsp_valid, "idle after reset");
}

void read_word(Vflash_reader &dut, uint32_t address, uint32_t value,
               unsigned stop = cycles)
{
    dut.req_valid = 1;
    dut.req_word = address >> 2;
    dut.eval();
    check(dut.req_ready, "reader did not accept next address");
    tick(dut);
    check(!dut.cs_n && !dut.sclk && !dut.rsp_valid, "select before command");
    const uint32_t header = 0x03000000 | address;
    unsigned bits = 0;
    for (unsigned i = 0; i < stop; ++i)
    {
        check(!dut.req_ready && !dut.rsp_valid && !dut.cs_n,
              "single pending read");
        // Change both inputs during a transaction, including a request held
        // up to the response. Only the accepting edge may capture an address.
        dut.req_word ^= 0x3fffff;
        dut.req_valid = i >= cycles / 2 || (i & 1);
        const unsigned lane = (bits / 8) % 4;
        const unsigned bit = 7 - (bits % 8);
        dut.miso = bits < 32 ? 1 : ((value >> (8 * lane + bit)) & 1);
        bool high = dut.sclk;
        tick(dut);
        const unsigned phase = i % 33;
        check(dut.sclk == (phase % 4 == 2 || phase % 4 == 3), "clock phase");
        if (!high && dut.sclk)
        {
            check(bits < 64, "extra SPI clock");
            const unsigned expected =
                bits < 32 ? (header >> (31 - bits)) & 1 : 0;
            check(dut.mosi == expected, "wire opcode, address or dummy data");
            ++bits;
        }
    }
    if (stop < cycles)
    {
        reset(dut);
        return;
    }
    check(bits == 64 && dut.cs_n && !dut.sclk, "complete transaction framing");
    check(dut.req_ready && dut.rsp_valid && dut.rsp_data == value,
          "one little-endian response");
}

} // namespace

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    VerilatedContext context;
    Vflash_reader dut(&context);
    reset(dut);
    read_word(dut, 0, 0);
    read_word(dut, 0xfffffc, 0xffffffff);
    for (unsigned i = 0; i < cycles; ++i)
    {
        read_word(dut, 0x55aa00, 0x12345678, i);
        read_word(dut, (i * 0x12047c) & 0xfffffc, i * 0x13579bdu);
    }
    dut.req_valid = 0;
    tick(dut);
    check(dut.req_ready && !dut.rsp_valid && dut.cs_n,
          "response lasts one cycle");
    context.coveragep()->write(argv[1]);
}
