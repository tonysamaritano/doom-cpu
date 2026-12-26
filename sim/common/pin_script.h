#pragma once

#include "uart_marker.h"
#include <algorithm>
#include <charconv>
#include <cstdint>
#include <istream>
#include <ostream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

// External CPU clocks continue through reset and time spent waiting on I/O.
// Each prompt converts its own range of offsets to absolute drive edges.
class PinScript
{
    struct Change
    {
        uint64_t edge;
        uint32_t mask;
    };
    struct Section
    {
        std::string prompt;
        size_t end;
    };
    std::vector<Change> changes;
    std::vector<Section> sections;
    size_t next = 0, armed = 1, applied = 0;
    UartMarker marker;
    std::ostream &trace;

    static uint64_t decimal(std::string_view field)
    {
        uint64_t value;
        const auto end = field.data() + field.size();
        auto result = std::from_chars(field.data(), end, value);
        if (result.ec != std::errc{} || result.ptr != end)
            throw std::invalid_argument("Expected a decimal pin script field");
        return value;
    }

  public:
    PinScript(std::istream &input, unsigned bits, std::ostream &log)
        : trace(log)
    {
        if (!bits || bits > 32)
            throw std::invalid_argument("Invalid input register width");
        std::string line;
        uint64_t last = 0;
        while (std::getline(input, line))
        {
            std::string_view row(line);
            const auto space = row.find(' ');
            if (space == row.npos)
                throw std::invalid_argument("Expected two pin script fields");
            auto key = row.substr(0, space), value = row.substr(space + 1);
            if (changes.empty())
            {
                if (key != "initial")
                    throw std::invalid_argument("Missing initial pin levels");
            }
            else if (key == "after")
            {
                if (!sections.empty() && !last)
                    throw std::invalid_argument("Empty pin script section");
                sections.push_back({{}, changes.size()});
                if (!decode_uart_bytes(value, sections.back().prompt))
                    throw std::invalid_argument("Invalid pin script prompt");
                last = 0;
                continue;
            }
            else
            {
                const auto offset = decimal(key);
                if (sections.empty() || offset <= last)
                    throw std::invalid_argument("Invalid pin script offset");
                last = offset;
                ++sections.back().end;
            }
            const auto mask = decimal(value);
            if (mask >= (uint64_t{1} << bits))
                throw std::invalid_argument("Pin mask out of range");
            changes.push_back({last, static_cast<uint32_t>(mask)});
        }
        if (!input.eof() || input.bad() || changes.empty() ||
            (!sections.empty() && !last))
            throw std::invalid_argument("Incomplete pin script");
        trace << "pins edge 0 " << changes.front().mask << '\n';
    }

    void reset(uint64_t clock)
    {
        marker.reset();
        trace << "pins epoch " << clock << '\n';
    }

    void record_read(uint64_t clock, uint64_t count, uint32_t value) const
    {
        trace << "pins read " << clock << ' ' << count << ' ' << value << '\n';
    }

    // Drive the RTL on each edge. The interpreter can skip intervening clocks.
    uint32_t advance(uint64_t clock)
    {
        while (applied + 1 < armed && changes[applied + 1].edge <= clock)
        {
            const auto &change = changes[++applied];
            trace << "pins edge " << change.edge << ' ' << change.mask << '\n';
        }
        return changes[applied].mask;
    }

    void consume(uint64_t clock, uint8_t byte)
    {
        advance(clock);
        if (next == sections.size() || applied + 1 < armed ||
            !marker.consume(sections[next].prompt, byte))
            return;
        const auto end = sections[next].end;
        if (changes[end - 1].edge > UINT64_MAX - clock)
            throw std::overflow_error("Pin script edge overflow");
        ++next;
        trace << "pins origin " << clock << ' ' << next << '\n';
        while (armed < end)
            changes[armed++].edge += clock;
    }

    // A synchronized read may need a value that has already been superseded.
    uint32_t levels(uint64_t edge) const
    {
        auto later =
            std::upper_bound(changes.begin(), changes.begin() + armed, edge,
                             [](uint64_t t, const Change &change)
                             {
                                 return t < change.edge;
                             });
        return (later - 1)->mask;
    }

    bool done() const
    {
        return next == sections.size() && applied + 1 == armed;
    }
};
