#pragma once

#include <cstdint>
#include <optional>
#include <stdexcept>

// Hash only the RGB565 words actually strobed after RAMWR. Startup fills
// the entire panel. Each game frame updates the centered window alone.
class TftPins
{
    bool previous_wr = true, selected = false, writing = false;
    unsigned frames = 0;
    unsigned bytes = 0;
    uint32_t digest = 0;
    uint8_t upper = 0;

  public:
    unsigned frame_count() const
    {
        return frames;
    }

    std::optional<uint32_t> sample(bool reset_n, bool cs_n, bool wr_n, bool dc,
                                   uint8_t data)
    {
        if (!reset_n)
        {
            *this = TftPins{};
            return {};
        }
        const bool write = !previous_wr && wr_n;
        previous_wr = wr_n;
        if (cs_n)
        {
            if (!selected)
                return {};
            if (bytes != 2 * 320 * (frames == 0 ? 480 : 426))
                throw std::runtime_error("Incomplete TFT window");
            selected = writing = false;
            ++frames;
            return digest;
        }
        if (!selected)
        {
            selected = true;
            bytes = 0;
            digest = 2166136261u;
        }
        if (write && !dc)
            writing = data == 0x2c;
        if (write && dc && writing)
        {
            if (bytes++ & 1)
                digest = (digest ^ ((upper << 8) | data)) * 16777619u;
            else
                upper = data;
        }
        return {};
    }
};
