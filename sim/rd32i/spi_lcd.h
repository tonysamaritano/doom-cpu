#pragma once
#include <cstdint>
#include <vector>

// Fixed full-screen RGB565 RAM-write transaction, mode 0, MSB first.
class SpiLcd
{
  public:
    static constexpr unsigned width = 320, height = 200;
    std::vector<uint8_t> pixels = std::vector<uint8_t>(width * height * 3);
    bool complete = false;

    bool sample(bool cs_n, bool clock, bool data_mode, bool mosi)
    {
        const bool rising = clock && !previous_clock;
        previous_clock = clock;
        if (cs_n)
        {
            if (selected)
            {
                if (bits || bytes != 1 + width * height * 2)
                    return false;
                complete = true;
            }
            selected = false;
            return !clock;
        }
        if (!selected)
        {
            complete = false;
            selected = true;
            bits = bytes = 0;
        }
        if (!rising)
            return true;
        if (data_mode != (bytes != 0) || bytes >= 1 + width * height * 2)
            return false;
        shift = (shift << 1) | mosi;
        if (++bits != 8)
            return true;
        bits = 0;
        if (bytes == 0 && shift != 0x2c)
            return false;
        if (bytes % 2)
            high = shift;
        else if (bytes)
        {
            const unsigned pixel = (high << 8) | shift;
            const unsigned r = pixel >> 11, g = (pixel >> 5) & 63,
                           b = pixel & 31;
            const unsigned offset = (bytes / 2 - 1) * 3;
            pixels[offset] = (r << 3) | (r >> 2);
            pixels[offset + 1] = (g << 2) | (g >> 4);
            pixels[offset + 2] = (b << 3) | (b >> 2);
        }
        ++bytes;
        return true;
    }

  private:
    bool previous_clock = false, selected = false;
    unsigned bits = 0, bytes = 0;
    uint8_t shift = 0, high = 0;
};
