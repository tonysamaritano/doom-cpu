#pragma once

#include "uart_marker.h"
#include <cstdint>
#include <fstream>
#include <string>
#include <string_view>
#include <vector>

struct UartBurst
{
    std::string_view bytes;
    bool bad_stop = false;
    bool reset = false;
};

// Each prompt triggers a burst or, on RTL, a reset. The simulator owns wire
// timing and the caller checks the transcript, including concurrent output.
class UartDialog
{
    struct Turn
    {
        std::string prompt, reply;
        bool bad_stop = false;
        bool reset = false;
    };
    std::vector<Turn> turns;
    std::size_t next = 0;
    UartMarker marker;

    UartBurst take()
    {
        const auto &turn = turns[next++];
        return {turn.reply, turn.bad_stop, turn.reset};
    }

  public:
    bool open(const char *path, bool allow_reset = false)
    {
        std::ifstream input(path);
        std::string line;
        while (std::getline(input, line))
        {
            std::string_view row(line);
            constexpr std::string_view fault = " bad-stop";
            const bool bad_stop =
                row.size() >= fault.size() &&
                row.substr(row.size() - fault.size()) == fault;
            if (bad_stop)
                row.remove_suffix(fault.size());
            const auto space = row.find(' ');
            const auto prompt = row.substr(0, space);
            const bool immediate =
                prompt == "-" && (turns.empty() || turns.back().reset);
            auto &turn = turns.emplace_back();
            if (space == row.npos ||
                (!immediate && !decode_uart_bytes(prompt, turn.prompt)))
                return false;
            const auto reply = row.substr(space + 1);
            if (allow_reset && !immediate && !bad_stop && reply == "reset")
                turn.reset = true;
            else if (!decode_uart_bytes(reply, turn.reply) ||
                     (bad_stop && turn.reply.size() != 1))
                return false;
            turn.bad_stop = bad_stop;
        }
        return input.eof() && !input.bad() && !turns.empty();
    }

    bool done() const
    {
        return next == turns.size();
    }

    UartBurst initial()
    {
        if (!done() && turns[next].prompt.empty())
            return take();
        return {};
    }

    UartBurst consume(uint8_t byte)
    {
        if (done() || !marker.consume(turns[next].prompt, byte))
            return {};
        return take();
    }
};
