#include "framebuffer.h"
#include "verilated_sram.h"

bool SramFramebuffer::in_sram() const
{
    constexpr uint32_t base = RD32I_SRAM_BASE;
    constexpr uint64_t sram_bytes = RD32I_SRAM_SIZE;
    const uint64_t row_bytes = uint64_t{size.width} * 2;
    if (address < base || size.width == 0 || size.height == 0 ||
        stride < row_bytes)
        return false;
    const uint64_t offset = address - base;
    const uint64_t span = uint64_t{size.height - 1} * stride + row_bytes;
    return offset < sram_bytes && span <= sram_bytes - offset;
}

std::vector<uint8_t> SramFramebuffer::snapshot(const Vrisc_doom_soc &soc) const
{
    // Read the simulated byte lanes after the clock edge that commits stores.
    const VerilatedSram sram(soc);

    std::vector<uint8_t> pixels(size_t{size.width} * size.height * 3);
    auto output = pixels.begin();
    for (uint32_t y = 0; y < size.height; ++y)
    {
        size_t offset = size_t{address - RD32I_SRAM_BASE} + size_t{y} * stride;
        for (uint32_t x = 0; x < size.width; ++x, offset += 2)
        {
            const unsigned pixel = sram[offset] | sram[offset + 1] << 8;
            const unsigned r = pixel >> 11;
            const unsigned g = (pixel >> 5) & 63;
            const unsigned b = pixel & 31;
            *output++ = (r << 3) | (r >> 2);
            *output++ = (g << 2) | (g >> 4);
            *output++ = (b << 3) | (b >> 2);
        }
    }
    return pixels;
}
