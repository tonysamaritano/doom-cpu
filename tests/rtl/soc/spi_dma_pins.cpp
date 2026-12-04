#include "../peripheral_test.h"
#include "Vrisc_doom_soc.h"
#include "rom_image.h"

// An LCD-side observer: ignore internal addresses, decoded writes and DMA
// state.
int main(int argc, char **argv)
{
    check(argc == 2, "expected fixture ROM");
    const auto rom = load_rom(argv[1], RD32I_ROM_SIZE);
    check(!rom.empty(), "cannot load fixture");
    VerilatedContext context;
    Vrisc_doom_soc soc(&context);
    soc.rx = 1;
    soc.spi_miso = 0;
    bool selected = false;
    unsigned bits = 0;
    unsigned value = 0;
    unsigned bytes = 0;
    constexpr unsigned pixel_bytes = 320 * 200 * 2;
    for (unsigned cycle = 0; cycle < 16000000; ++cycle)
    {
        soc.reset = cycle < 2;
        soc.clk = 0;
        soc.eval();
        auto index = soc.rom_address / 4;
        soc.rom_data = index < rom.size() ? rom[index] : 0;
        bool sclk = soc.spi_sclk;
        soc.clk = 1;
        soc.eval();
        check(!soc.halted, "CPU halted");
        if (soc.reset)
            continue;
        if (soc.spi_cs_n)
        {
            check(!soc.spi_sclk, "SPI clock outside selection");
            if (selected)
            {
                check(bits == 0 && bytes == 1 + pixel_bytes,
                      "truncated LCD transaction");
                return 0;
            }
            continue;
        }
        selected = true;
        if (!sclk && soc.spi_sclk)
        {
            check(soc.spi_dc == (bytes != 0),
                  "incorrect LCD command/data phase");
            value = ((value << 1) | soc.spi_mosi) & 255;
            if (++bits == 8)
            {
                unsigned expected =
                    bytes == 0 ? 0x2c : (0x53 + ((bytes - 1) ^ 1u) * 37) & 255;
                check(bytes <= pixel_bytes && value == expected,
                      "wrong SPI payload");
                ++bytes;
                bits = 0;
            }
        }
    }
    check(false, "firmware did not finish the LCD transaction");
}
