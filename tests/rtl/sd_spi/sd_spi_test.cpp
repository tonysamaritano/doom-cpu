#include "../peripheral_test.h"
#include "Vsd_spi.h"
#include "verilated_cov.h"

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage file");
    VerilatedContext context;
    Vsd_spi sd(&context);
    sd.reset = 1;
    tick(sd);
    check(!sd.req_ready && !sd.rsp_valid && sd.cs_n && !sd.sclk && sd.mosi,
          "reset");
    sd.reset = 0;
    auto request = [&](unsigned word, bool write = false, unsigned value = 0,
                       unsigned mask = 1)
    {
        sd.req_word = word;
        sd.req_write = write;
        sd.req_mask = mask;
        sd.req_data = value;
        sd.req_valid = 1;
        sd.eval();
        check(sd.req_ready, "idle request");
        tick(sd);
        check(sd.rsp_valid, "one response per request");
        sd.req_valid = 0;
        return sd.rsp_data;
    };
    for (unsigned mask : {2u, 4u, 8u})
    {
        request(2, true, 1, mask);
        check(sd.cs_n && !request(2), "ignored select byte lane");
    }
    for (unsigned bit = 8; bit < 32; ++bit)
        request(2, true, 1u << bit);
    check(sd.cs_n && request(3) == 255 && request(1) == 0, "initial state");
    check(request(3, false, 0, 2) == 0, "inactive lane");
    for (unsigned divisor : {256u, 82u, 84u, 4u, 2u})
    {
        request(3, true, divisor == 2 ? 0 : divisor - 1);
        check(request(3) == divisor - 1, "clamped reload");
        for (unsigned value : {255u, 0u, 0xa5u})
        {
            bool selected = divisor != 256;
            request(2, true, selected);
            check(request(2) == selected && sd.cs_n != selected, "select");
            request(0, true, value);
            sd.req_valid = 1;
            sd.req_write = 1;
            sd.req_word = 3;
            sd.req_data = 23;
            for (unsigned i = 0; i < 16 * divisor; ++i)
            {
                unsigned bit = 7 - i / (2 * divisor);
                sd.miso = ((value ^ 0xff) >> bit) & 1;
                sd.eval();
                check(!sd.req_ready && sd.cs_n != selected,
                      "held write during byte");
                check(sd.sclk == ((i / divisor) & 1) &&
                          sd.mosi == ((value >> bit) & 1),
                      "phase/data");
                tick(sd);
                check(!sd.rsp_valid, "no repeated response");
            }
            check(sd.req_ready && !sd.sclk && sd.mosi, "idle after last fall");
            tick(sd);
            check(sd.rsp_valid && request(3) == 23,
                  "accepted deferred divider");
            check(request(0) == (value ^ 255), "received byte");
            request(3, true, divisor - 1);
        }
    }
    request(0, true, 0);
    tick(sd);
    sd.reset = 1;
    tick(sd);
    check(sd.cs_n && !sd.sclk && sd.mosi && !sd.rsp_valid, "reset while busy");
    context.coveragep()->write(argv[1]);
}
