#pragma once

#include <charconv>
#include <cstdint>
#include <string>
#include <string_view>

inline bool decode_uart_bytes(std::string_view hex, std::string &bytes)
{
    if (hex.empty() || hex.size() % 2)
        return false;
    while (!hex.empty())
    {
        unsigned byte;
        const auto end = hex.data() + 2;
        const auto parsed = std::from_chars(hex.data(), end, byte, 16);
        if (parsed.ec != std::errc{} || parsed.ptr != end)
            return false;
        bytes.push_back(static_cast<char>(byte));
        hex.remove_prefix(2);
    }
    return true;
}

class UartMarker
{
    std::string suffix;

  public:
    void reset()
    {
        suffix.clear();
    }

    bool consume(std::string_view prompt, uint8_t byte)
    {
        suffix.push_back(static_cast<char>(byte));
        if (suffix.size() > prompt.size())
            suffix.erase(0, 1);
        if (suffix != prompt)
            return false;
        reset();
        return true;
    }
};
