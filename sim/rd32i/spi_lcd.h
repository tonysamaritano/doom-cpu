#pragma once

#include "display.h"

// Fixed full-screen RGB565 RAM-write transaction, mode 0, MSB first.
class SpiLcd
{
  public:
    static constexpr ImageSize size{320, 200};

    const std::vector<uint8_t> *frame() const
    {
        return completed_frames ? &displayed : nullptr;
    }

    uint64_t frame_count() const
    {
        return completed_frames;
    }

    bool receiving_frame() const
    {
        return selected;
    }

    // Stop sampling on the first protocol error.
    const char *sample(bool cs_n, bool clock, bool data_mode, bool mosi)
    {
        const bool rising = clock && !previous_clock;
        previous_clock = clock;
        if (cs_n)
        {
            if (clock)
                return "clock high while chip select is inactive";
            if (selected)
            {
                if (bits != 0 || bytes != transaction_bytes)
                    return "chip select released before the full frame";
                displayed.swap(incoming);
                ++completed_frames;
                selected = false;
            }
            return nullptr;
        }
        if (!selected)
        {
            if (clock)
                return "clock high at chip selection";
            selected = true;
            bits = bytes = 0;
        }
        if (!rising)
            return nullptr;
        if (bytes == transaction_bytes)
            return "extra clock after the full frame";
        if (data_mode != (bytes != 0))
            return "unexpected data/command pin level";
        shift = (shift << 1) | mosi;
        if (++bits != 8)
            return nullptr;
        bits = 0;
        if (bytes == 0 && shift != 0x2c)
            return "expected RAM-write command 0x2c";
        if (bytes % 2)
            high = shift;
        else if (bytes)
        {
            const unsigned pixel = (high << 8) | shift;
            const unsigned r = pixel >> 11, g = (pixel >> 5) & 63,
                           b = pixel & 31;
            const unsigned offset = (bytes / 2 - 1) * 3;
            incoming[offset] = (r << 3) | (r >> 2);
            incoming[offset + 1] = (g << 2) | (g >> 4);
            incoming[offset + 2] = (b << 3) | (b >> 2);
        }
        ++bytes;
        return nullptr;
    }

  private:
    static constexpr unsigned pixel_count = size.width * size.height;
    static constexpr unsigned transaction_bytes = 1 + pixel_count * 2;
    std::vector<uint8_t> incoming = std::vector<uint8_t>(pixel_count * 3);
    std::vector<uint8_t> displayed = std::vector<uint8_t>(pixel_count * 3);
    uint64_t completed_frames = 0;
    bool previous_clock = false, selected = false;
    unsigned bits = 0, bytes = 0;
    uint8_t shift = 0, high = 0;
};
