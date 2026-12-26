#pragma once

#include <cstdint>
#include <optional>
#include <string_view>

class UartStopLine
{
  public:
    // LF ends a line. A terminal CR belongs to the exact byte match.
    static bool valid(std::string_view text)
    {
        if (!text.empty() && text.back() == '\r')
            text.remove_suffix(1);
        return !text.empty() && text.find_first_of("\r\n") == text.npos;
    }

    explicit UartStopLine(std::optional<std::string_view> text) : marker(text)
    {
    }

    bool consume(uint8_t byte)
    {
        if (!marker)
            return false;
        if (byte == '\n')
        {
            const bool complete = matches && length == marker->size();
            length = 0;
            matches = true;
            return complete;
        }
        if (matches)
        {
            matches = length < marker->size() &&
                      byte == static_cast<uint8_t>((*marker)[length]);
            ++length;
        }
        return false;
    }

  private:
    std::optional<std::string_view> marker;
    std::size_t length = 0;
    bool matches = true;
};
