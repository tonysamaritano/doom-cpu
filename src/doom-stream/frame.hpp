#pragma once

#include "protocol.h"
#include <array>
#include <cstring>

namespace stream
{
struct Frame
{
    std::array<uint8_t, STREAM_WIDTH * STREAM_HEIGHT> pixels;
    std::array<uint16_t, 256> palette;
    uint32_t number;

    void render(uint16_t *out) const
    {
        for (uint8_t index : pixels)
            *out++ = palette[index];
    }
};

// Keep two adjacent frames so that a delayed palette can cross a frame
// boundary. A partial frame is never shown or copied into its successor.
class Receiver
{
    struct Slot
    {
        uint64_t parts = 0;
        Frame frame;
    };
    Slot slots[2];
    uint32_t session, newest = 0, last = 0;
    bool started = false, shown = false;

  public:
    explicit Receiver(uint32_t token) : session(token)
    {
    }
    const Frame *accept(const uint8_t *p, size_t size)
    {
        if (size < STREAM_HEADER || std::memcmp(p, "IDX1", 4) ||
            stream_read32(p + 4) != session)
            return nullptr;
        uint32_t frame = stream_read32(p + 8);
        unsigned part = stream_read16(p + 12);
        if (part > STREAM_PALETTE ||
            size != STREAM_HEADER +
                        (part == STREAM_PALETTE ? 512 : STREAM_STRIPE) ||
            (shown && !stream_newer(frame, last)))
            return nullptr;
        if (!started || stream_newer(frame, newest))
        {
            newest = frame;
            started = true;
        }
        if (newest - frame > 1)
            return nullptr;
        Slot &slot = slots[frame & 1];
        if (!slot.parts || slot.frame.number != frame)
        {
            slot.parts = 0;
            slot.frame.number = frame;
        }
        uint64_t flag = UINT64_C(1) << part;
        if (slot.parts & flag)
            return nullptr;
        slot.parts |= flag;
        p += STREAM_HEADER;
        if (part == STREAM_PALETTE)
        {
            for (auto &color : slot.frame.palette)
            {
                color = stream_read16(p);
                p += 2;
            }
        }
        else
            std::memcpy(slot.frame.pixels.data() + STREAM_STRIPE * part, p,
                        STREAM_STRIPE);
        if (slot.parts != (UINT64_C(2) << STREAM_PALETTE) - 1)
            return nullptr;
        shown = true;
        last = frame;
        return &slot.frame;
    }
};
} // namespace stream
