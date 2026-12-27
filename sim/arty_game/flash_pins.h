#pragma once

#include <cstdint>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <vector>

// The input file starts at the firmware slot. All other locations read
// erased. Decode the SPI pins without inspecting the reader's internals.
class FlashPins
{
    std::vector<uint8_t> slot;
    bool high = false;
    unsigned bits = 0;
    uint32_t command = 0;

  public:
    uint64_t reads = 0;

    void load(const char *path)
    {
        std::ifstream file(path, std::ios::binary);
        if (!file)
            throw std::runtime_error("Cannot open flash slot");
        slot.assign(std::istreambuf_iterator<char>(file), {});
        if (slot.size() > FLASH_BYTES - FLASH_OFFSET)
            throw std::runtime_error("Flash overflow");
    }

    bool sample(bool reset, bool cs_n, bool clk, bool mosi)
    {
        if (reset || cs_n)
        {
            if (!reset && (clk || (bits && bits != 64)))
                throw std::runtime_error("Incomplete NOR command");
            if (!reset && bits)
                ++reads;
            bits = command = 0;
            high = false;
            return true;
        }
        if (clk && !high)
        {
            if (bits < 32)
                command = (command << 1) | mosi;
            ++bits;
            if (bits > 64 || (bits == 8 && command != 3))
                throw std::runtime_error("Unexpected NOR command");
        }
        high = clk;
        if (bits < 32 || bits >= 64)
            return true;
        const uint32_t offset =
            (command & 0xffffff) + (bits - 32) / 8 - FLASH_OFFSET;
        return offset >= slot.size() || ((slot[offset] >> (7 - bits % 8)) & 1);
    }
};
