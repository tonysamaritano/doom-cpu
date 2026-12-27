#pragma once

#include <charconv>
#include <deque>
#include <iostream>
#include <stdexcept>
#include <string>

// A pin-level peer. Each line carries one frame from preamble through
// FCS in wire byte order. No TAP device, sockets or host network needed.
class MiiPins
{
    std::string incoming, outgoing;
    std::deque<std::string> packets;
    size_t index = 0;
    int low = -1;
    unsigned gap = 0;

  public:
    template <class Soc> void drive(Soc &soc)
    {
        soc.eth_rxerr = 0;
        soc.eth_rx_dv = 0;
        soc.eth_rxd = 0;
        if (gap)
            --gap;
        else if (index < incoming.size())
        {
            const char *digit = incoming.data() + (index ^ 1);
            unsigned nibble;
            if (std::from_chars(digit, digit + 1, nibble, 16).ec != std::errc{})
                throw std::runtime_error("Invalid MII hex digit");
            soc.eth_rxd = nibble;
            soc.eth_rx_dv = 1;
            if (++index == incoming.size())
                gap = 24;
        }
        if (soc.eth_tx_en)
        {
            if (low == -1)
                low = soc.eth_txd;
            else
            {
                constexpr char hex[] = "0123456789abcdef";
                outgoing += hex[soc.eth_txd];
                outgoing += hex[low];
                low = -1;
            }
        }
        else if (low != -1)
            throw std::runtime_error("Odd TX nibble count");
        else if (!outgoing.empty())
        {
            if (packets.size() == 32)
                throw std::runtime_error("MII test peer stalled");
            packets.push_back(outgoing);
            outgoing.clear();
        }
    }

    template <class Tick> void exchange(Tick tick)
    {
        std::cout << "MII ready" << std::endl;
        for (;;)
        {
            std::string line;
            if (!std::getline(std::cin, line))
                throw std::runtime_error("MII peer disconnected");
            if (line == "quit")
                return;
            if (line.size() % 2 || line.size() > 3052)
                throw std::runtime_error("Bad MII packet length");
            incoming = line;
            index = 0;
            for (unsigned i = 0;
                 i < 2000000 && (packets.empty() || index < incoming.size());
                 ++i)
                tick();
            std::cout << "MII ";
            if (!packets.empty())
            {
                std::cout << packets.front();
                packets.pop_front();
            }
            std::cout << std::endl;
        }
    }
};
