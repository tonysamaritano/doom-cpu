#include "framebuffer.h"
#include "Vrisc_doom_soc.h"
#include "Vrisc_doom_soc___024root.h"
#include <array>
#include <cstdio>
#include <fstream>

bool Framebuffer::in_sram() const
{
    constexpr uint32_t base = RD32I_SRAM_BASE;
    constexpr uint64_t size = RD32I_SRAM_SIZE;
    const uint64_t row_bytes = uint64_t{width} * 2;
    if (address < base || width == 0 || height == 0 || stride < row_bytes)
        return false;
    const uint64_t offset = address - base;
    const uint64_t span = uint64_t{height - 1} * stride + row_bytes;
    return offset < size && span <= size - offset;
}

std::vector<uint8_t> Framebuffer::snapshot(const Vrisc_doom_soc &soc) const
{
    // Read the simulated byte lanes after the clock edge that commits stores.
    const auto &ram = *soc.rootp;
    const std::array lanes = {
        &ram.risc_doom_soc__DOT__with_sram0__DOT__ram__DOT__byte_lane__BRA__0__KET____DOT__mem
             [0],
        &ram.risc_doom_soc__DOT__with_sram0__DOT__ram__DOT__byte_lane__BRA__1__KET____DOT__mem
             [0],
        &ram.risc_doom_soc__DOT__with_sram0__DOT__ram__DOT__byte_lane__BRA__2__KET____DOT__mem
             [0],
        &ram.risc_doom_soc__DOT__with_sram0__DOT__ram__DOT__byte_lane__BRA__3__KET____DOT__mem
             [0],
    };
    auto byte_at = [&lanes](size_t offset)
    {
        return lanes[offset % 4][offset / 4];
    };

    std::vector<uint8_t> pixels(size_t{width} * height * 3);
    auto output = pixels.begin();
    for (uint32_t y = 0; y < height; ++y)
    {
        size_t offset = size_t{address - RD32I_SRAM_BASE} + size_t{y} * stride;
        for (uint32_t x = 0; x < width; ++x, offset += 2)
        {
            const unsigned pixel = byte_at(offset) | byte_at(offset + 1) << 8;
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

bool Framebuffer::write_ppm(const char *path,
                            const std::vector<uint8_t> &pixels) const
{
    std::ofstream output(path, std::ios::binary);
    output << "P6\n" << width << ' ' << height << "\n255\n";
    output.write(reinterpret_cast<const char *>(pixels.data()), pixels.size());
    output.close();
    if (output)
        return true;
    std::fprintf(stderr, "Cannot write framebuffer image %s\n", path);
    return false;
}
