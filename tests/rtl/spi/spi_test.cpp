#include "../peripheral_test.h"
#include "Vspi.h"
#include "verilated_cov.h"

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    VerilatedContext context;
    Vspi spi(&context);
    spi.reset = 1;
    tick(spi);
    check(spi.cs_n && !spi.sclk && !spi.dc && !spi.req_ready, "SPI reset");
    spi.reset = 0;
    auto request =
        [&](bool write, unsigned word, unsigned data, unsigned mask = 1)
    {
        spi.req_valid = 1;
        spi.req_word = word;
        spi.req_write = write;
        spi.req_mask = mask;
        spi.req_data = data;
        spi.eval();
        check(spi.req_ready, "unexpected MMIO stall");
        tick(spi);
        check(spi.rsp_valid, "missing MMIO reply");
        spi.req_valid = 0;
        return spi.rsp_data;
    };
    request(true, 2, 3, 2);
    check(spi.cs_n && !spi.dc, "inactive control lane");
    request(true, 0, 0xff, 2);
    check(request(false, 1, 0) == 1, "idle status");
    request(true, 1, 7);
    request(true, 3, 7);
    check(!request(false, 3, 0) && !request(false, 1, 0, 2), "reserved reads");
    request(true, 2, 3);
    check(!spi.cs_n && spi.dc && request(false, 2, 0) == 3, "select and D/C");
    for (unsigned value = 0; value < 256; ++value)
    {
        unsigned reply = value ^ 0x69;
        request(true, 0, value);
        for (int bit = 7; bit >= 0; --bit)
        {
            spi.miso = (reply >> bit) & 1;
            spi.req_write = 1;
            spi.req_word = bit & 1 ? 2 : 0;
            spi.eval();
            check(!spi.req_ready, "busy data/control must stall");
            // The first half-period is exactly two clocks. Read status during
            // it.
            spi.req_word = 1;
            spi.req_write = 0;
            spi.req_valid = 1;
            tick(spi);
            check(!spi.sclk && spi.rsp_data == 2, "low phase and busy status");
            spi.req_valid = 0;
            tick(spi);
            check(spi.sclk && spi.mosi == ((value >> bit) & 1),
                  "rising edge data");
            spi.miso = !spi.miso;
            tick(spi);
            check(spi.sclk && spi.mosi == ((value >> bit) & 1),
                  "high phase hold");
            tick(spi);
            check(!spi.sclk && !spi.cs_n && spi.dc, "falling edge and framing");
        }
        check(request(false, 0, 0) == reply, "received byte");
    }
    request(true, 2, 0);
    check(spi.cs_n && !spi.dc, "firmware releases chip select");
    request(true, 0, 0xff);
    tick(spi);
    spi.reset = 1;
    tick(spi);
    spi.reset = 0;
    check(spi.cs_n && !spi.sclk && !spi.rsp_valid && !spi.mosi,
          "abort on reset");
    check(request(false, 1, 0) == 1 && !request(false, 0, 0), "clean restart");
    context.coveragep()->write(argv[1]);
}
