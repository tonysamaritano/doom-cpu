// Replace a just-enqueued TP0 span with the independently generated command.
// This keeps the observed CPU, bus and queue timing while replaying TP0 writes.
#ifndef DOOM_CPU_SPAN_GATE_REPLAY_H
#define DOOM_CPU_SPAN_GATE_REPLAY_H

#include "Vrisc_doom_soc___024root.h"

#include <array>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

class SpanReplay
{
    struct Row
    {
        uint64_t frame;
        uint64_t cycle;
        std::array<uint32_t, 6> fields;
    };

  public:
    SpanReplay()
    {
        const char *path = std::getenv("DOOM_SPAN_REPLAY");
        if (!path)
            return;
        std::ifstream file(path);
        if (!file)
            throw std::runtime_error("cannot open predicted span command CSV");
        std::string row;
        std::getline(file, row);
        if (!row.empty() && row.back() == '\r')
            row.pop_back();
        if (row != "frame,plane,y,x1,x2,cycle,dest,count,position,step,source,"
                   "colormap")
            throw std::runtime_error(
                "unexpected predicted span command CSV columns");
        while (std::getline(file, row))
        {
            std::istringstream line(row);
            std::array<uint64_t, 12> cells;
            for (auto &cell : cells)
            {
                std::string field;
                if (!std::getline(line, field, ','))
                    throw std::runtime_error(
                        "incomplete predicted span command row");
                cell = std::stoull(field);
            }
            commands.push_back({cells[0],
                                cells[5],
                                {uint32_t(cells[6]), uint32_t(cells[7]),
                                 uint32_t(cells[8]), uint32_t(cells[9]),
                                 uint32_t(cells[10]), uint32_t(cells[11])}});
        }
        enabled = true;
    }

    void sample(const Vrisc_doom_soc___024root &root, uint64_t frame,
                uint64_t cycle)
    {
        if (!enabled ||
            !root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__enqueue ||
            root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__column_go)
            return;
        if (used == commands.size() || commands[used].frame != frame ||
            commands[used].cycle != cycle)
            throw std::runtime_error(
                "predicted span command does not match its queue slot");
        slot = root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__queue_write;
        pending = true;
    }

    void write(Vrisc_doom_soc___024root &root)
    {
        if (!pending)
            return;
        const auto &[dest, count, position, step, source, colormap] =
            commands[used++].fields;
        const bool disjoint =
            uint64_t(dest) + count < source || uint64_t(source) + 4095 < dest;
        auto &entry =
            root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__queue[slot];
        // FIFO layout is {overlap_safe, column, dest, count, position, step,
        // source, colormap[31:8]}. Each Verilator word holds 32 bits.
        entry[0] = (colormap >> 8) | (source << 24);
        entry[1] = (source >> 8) | (step << 24);
        entry[2] = (step >> 8) | (position << 24);
        entry[3] = (position >> 8) | (count << 24);
        entry[4] = (count >> 8) | (dest << 24);
        entry[5] = (dest >> 8) | (uint32_t(disjoint) << 25);
        pending = false;
    }

    void finish() const
    {
        if (used != commands.size())
            throw std::runtime_error("unconsumed predicted span commands");
    }

  private:
    bool enabled = false;
    bool pending = false;
    unsigned slot = 0;
    size_t used = 0;
    std::vector<Row> commands;
};

#endif
