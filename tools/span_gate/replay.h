// Replace a just-enqueued TP0 command with the independently generated command.
// This keeps the observed CPU, bus and queue timing while replaying TP0 writes.
#ifndef DOOM_CPU_SPAN_GATE_REPLAY_H
#define DOOM_CPU_SPAN_GATE_REPLAY_H

#include "Vrisc_doom_soc___024root.h"

#include <algorithm>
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
        bool column;
        std::array<uint32_t, 6> fields;
    };

  public:
    SpanReplay()
    {
        if (const char *path = std::getenv("DOOM_SPAN_REPLAY"))
        {
            load(path, false);
            check_spans = true;
        }
        if (const char *path = std::getenv("DOOM_WALL_REPLAY"))
            load(path, true);
        std::sort(commands.begin(), commands.end(),
                  [](const Row &a, const Row &b)
                  {
                      return a.cycle < b.cycle;
                  });
    }

  private:
    void load(const char *path, bool column)
    {
        std::ifstream file(path);
        if (!file)
            throw std::runtime_error("cannot open predicted TP0 command CSV");
        std::string row;
        std::getline(file, row);
        if (!row.empty() && row.back() == '\r')
            row.pop_back();
        const std::string fields =
            ",cycle,dest,count,position,step,source,colormap";
        if (row !=
            (column ? "frame,run,x,tier,y" : "frame,plane,y,x1,x2") + fields)
            throw std::runtime_error(
                "unexpected predicted TP0 command CSV columns");
        while (std::getline(file, row))
        {
            std::istringstream line(row);
            std::array<uint64_t, 12> cells;
            for (auto &cell : cells)
            {
                std::string field;
                if (!std::getline(line, field, ','))
                    throw std::runtime_error(
                        "incomplete predicted TP0 command row");
                cell = std::stoull(field);
            }
            commands.push_back({cells[0],
                                cells[5],
                                column,
                                {uint32_t(cells[6]), uint32_t(cells[7]),
                                 uint32_t(cells[8]), uint32_t(cells[9]),
                                 uint32_t(cells[10]), uint32_t(cells[11])}});
        }
        enabled = true;
    }

  public:
    void sample(const Vrisc_doom_soc___024root &root, uint64_t frame,
                uint64_t cycle)
    {
        if (!enabled ||
            !root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__enqueue)
            return;
        const bool column =
            root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__column_go;
        if (used == commands.size() || commands[used].cycle > cycle)
        {
            if (check_spans && !column)
                throw std::runtime_error("unexpected retained span command");
            return;
        }
        if (commands[used].frame != frame || commands[used].cycle != cycle ||
            commands[used].column != column)
            throw std::runtime_error(
                "predicted TP0 command does not match its queue slot");
        slot = root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__queue_write;
        pending = true;
    }

    void write(Vrisc_doom_soc___024root &root)
    {
        if (!pending)
            return;
        const auto &[frame, cycle, column, fields] = commands[used++];
        const auto &[dest, count, position, step, source, colormap] = fields;
        const uint64_t end =
            uint64_t(dest) + uint64_t(count) * (column ? 320 : 1);
        const uint64_t source_end = uint64_t(source) + (column ? 127 : 4095);
        const bool disjoint = end < source || source_end < dest;
        auto &entry =
            root.risc_doom_soc__DOT__with_tp0__DOT__tp0__DOT__queue[slot];
        // FIFO layout is {overlap_safe, column, dest, count, position, step,
        // source, colormap[31:8]}. Each Verilator word holds 32 bits.
        entry[0] = (colormap >> 8) | (source << 24);
        entry[1] = (source >> 8) | (step << 24);
        entry[2] = (step >> 8) | (position << 24);
        entry[3] = (position >> 8) | (count << 24);
        entry[4] = (count >> 8) | (dest << 24);
        entry[5] =
            (dest >> 8) | (uint32_t(column) << 24) | (uint32_t(disjoint) << 25);
        pending = false;
    }

    void finish() const
    {
        if (used != commands.size())
            throw std::runtime_error("unconsumed predicted TP0 commands");
    }

  private:
    bool check_spans = false;
    bool enabled = false;
    bool pending = false;
    unsigned slot = 0;
    size_t used = 0;
    std::vector<Row> commands;
};

#endif
