#pragma once

#include <charconv>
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
    std::string suffix;

    UartBurst take()
    {
        const auto &turn = turns[next++];
        return {turn.reply, turn.bad_stop, turn.reset};
    }

    static bool decode(std::string_view hex, std::string &bytes)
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
                (!immediate && !decode(prompt, turn.prompt)))
                return false;
            const auto reply = row.substr(space + 1);
            if (allow_reset && !immediate && !bad_stop && reply == "reset")
                turn.reset = true;
            else if (!decode(reply, turn.reply) ||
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
        if (done())
            return {};
        const auto &prompt = turns[next].prompt;
        suffix.push_back(static_cast<char>(byte));
        if (suffix.size() > prompt.size())
            suffix.erase(0, 1);
        if (suffix != prompt)
            return {};
        suffix.clear();
        return take();
    }
};
