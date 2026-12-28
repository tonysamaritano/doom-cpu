#pragma once

#include <charconv>
#include <deque>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>

// A pin-level peer. Each line carries one frame from preamble through
// FCS in wire byte order. No TAP device, sockets or host network needed.
class MiiPins
{
    std::ofstream trace;
    std::string incoming, outgoing;
    std::deque<std::string> packets;
    size_t index = 0;
    int low = -1;
    unsigned gap = 0, divider = 1, phase = 0;
    bool stopped = false;

  public:
    void set_divider(unsigned value)
    {
        divider = value;
    }

    void capture(const char *path)
    {
        trace.exceptions(std::ios::failbit | std::ios::badbit);
        trace.open(path, std::ios::binary);
    }

    void finish()
    {
        if (trace.is_open())
            trace.close();
    }

    // Use the 25 MHz edge schedule for a 100 or 10 Mb/s peer. A stopped
    // transmitter may still receive controls. Preserve the partial byte.
    template <class Soc> void drive(Soc &soc, bool edge)
    {
        soc.eth_tx_clk = soc.eth_rx_clk = 0;
        if (!edge || !divider || ++phase < divider)
            return;
        phase = 0;
        soc.eth_rx_clk = 1;
        soc.eth_tx_clk = !stopped;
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
        if (stopped)
            return;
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
            if (trace.is_open())
            {
                trace << outgoing << '\n';
                outgoing.clear();
                return;
            }
            if (packets.size() == 32)
                throw std::runtime_error("MII test peer stalled");
            packets.push_back(outgoing);
            outgoing.clear();
        }
    }

    template <class Tick, class Observe>
    void exchange(Tick tick, Observe observe)
    {
        std::cout << "MII ready" << std::endl;
        for (;;)
        {
            std::string line;
            if (!std::getline(std::cin, line))
                throw std::runtime_error("MII peer disconnected");
            if (line == "quit")
                return;
            if (line == "tx-stop" || line == "tx-resume")
            {
                stopped = line == "tx-stop";
                std::cout << "MII " << line << std::endl;
                continue;
            }
            if (line.size() % 2 || line.size() > 3052)
                throw std::runtime_error("Bad MII packet length");
            if (!line.empty())
                observe(true, line.size() / 2);
            incoming = line;
            index = 0;
            for (unsigned i = 0;
                 i < 2000000 && (packets.empty() || index < incoming.size());
                 ++i)
                tick();
            std::cout << "MII ";
            if (!packets.empty())
            {
                observe(false, packets.front().size() / 2);
                std::cout << packets.front();
                packets.pop_front();
            }
            std::cout << std::endl;
        }
    }
};
