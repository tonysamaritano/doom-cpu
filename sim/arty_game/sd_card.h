#pragma once
#include <array>
#include <cstdint>
#include <cstdio>
#include <deque>
#include <fstream>
#include <map>
#include <stdexcept>
#include <string>
#include <string_view>

// SDHC SPI peer. The fixture is always opened read-only. Sector writes live
// in a private overlay so remounts see them but separate tests never do.
class SdCard
{
    using Sector = std::array<uint8_t, 512>;
    std::ifstream file;
    std::map<uint32_t, Sector> changed;
    std::deque<uint8_t> output;
    Sector incoming{};
    uint32_t sectors = 0, sector = 0, argument = 0;
    uint64_t idle = 0, reads = 0, writes = 0;
    unsigned bits = 0, request = 0, remaining = 0, write_pos = 0;
    uint64_t remove_at = UINT64_MAX;
    uint64_t corrupt_read = UINT64_MAX, corrupt_write = UINT64_MAX;
    uint64_t read_error = UINT64_MAX;
    unsigned read_delay = 0, write_busy = 1;
    bool removed = false, unplugged = false, stuck = false;
    bool high = false, ready = false, multi = false, writing = false;
    uint8_t in = 0, out = 0xff;

    void block(const uint8_t *p, size_t bytes)
    {
        if (bytes == 512)
            output.insert(output.end(), read_delay, 0xff);
        output.push_back(0xfe);
        output.insert(output.end(), p, p + bytes);
        output.insert(output.end(), 2, 0xff);
    }

    void read_sector()
    {
        if (sector >= sectors)
            throw std::runtime_error("SD read beyond card");
        if (sector == read_error)
        {
            // A card can signal a read error in place of the data token.
            output.push_back(0x01);
            multi = false;
            return;
        }
        Sector data;
        if (auto it = changed.find(sector); it != changed.end())
        {
            data = it->second;
            if (sector == corrupt_read)
                data[0] ^= 1;
        }
        else
        {
            file.seekg(uint64_t(sector) * data.size());
            if (!file.read(reinterpret_cast<char *>(data.data()), data.size()))
                throw std::runtime_error("SD fixture read");
        }
        ++reads;
        ++sector;
        block(data.data(), data.size());
    }

    void command()
    {
        switch (request)
        {
        case 0:
            if (idle < 74)
                throw std::runtime_error("Too few SD startup clocks");
            ready = false;
            output = {1};
            break;
        case 8:
            output = {1, 0, 0, 1, 0xaa};
            break;
        case 55:
            output.push_back(ready ? 0 : 1);
            break;
        case 41:
            ready = true;
            output = {0};
            break;
        case 58:
            output = {0, 0xc0, 0xff, 0x80, 0};
            break;
        case 9:
        {
            const uint32_t size = sectors / 1024 - 1;
            const uint8_t csd[16] = {0x40,
                                     0x0e,
                                     0,
                                     0x32,
                                     0x5b,
                                     0x59,
                                     0,
                                     uint8_t(size >> 16),
                                     uint8_t(size >> 8),
                                     uint8_t(size),
                                     0x7f,
                                     0x80,
                                     0x0a,
                                     0x40,
                                     0,
                                     1};
            output = {0};
            block(csd, 16);
            break;
        }
        case 12:
            multi = false;
            output = {0xff, 0};
            break;
        case 16:
        case 23:
            output = {0};
            break;
        case 17:
        case 18:
            sector = argument;
            multi = request == 18;
            output = {0};
            read_sector();
            break;
        case 24:
        case 25:
            sector = argument;
            writing = true;
            multi = request == 25;
            output = {0};
            break;
        default:
            throw std::runtime_error("Unexpected SD command " +
                                     std::to_string(request));
        }
    }

    void receive(uint8_t value)
    {
        if (write_pos)
        {
            if (write_pos <= 512)
                incoming[write_pos - 1] = value;
            if (++write_pos == 515)
            {
                if (sector >= sectors)
                    throw std::runtime_error("SD write beyond card");
                if (writes == remove_at)
                {
                    removed = unplugged = true;
                    // Reinitialization inserts the same card again. Each
                    // simulated removal happens at a single write boundary.
                    remove_at = UINT64_MAX;
                    idle = 0;
                    return;
                }
                if (sector == corrupt_write)
                    incoming[0] ^= 1;
                changed[sector++] = incoming;
                ++writes;
                writing = multi;
                write_pos = 0;
                output = {5};
                output.insert(output.end(), write_busy, 0);
                output.push_back(0xff);
            }
        }
        else if (remaining)
        {
            if (--remaining)
                argument = (argument << 8) | value;
            else
            {
                if ((request == 0 && value != 0x95) ||
                    (request == 8 && value != 0x87))
                    throw std::runtime_error("Invalid SD command CRC");
                command();
            }
        }
        else if (writing)
        {
            if (value == 0xfd)
                writing = multi = false;
            else if (value == (multi ? 0xfc : 0xfe))
                write_pos = 1;
        }
        else if ((value & 0xc0) == 0x40)
        {
            request = value & 63;
            argument = 0;
            remaining = 5;
            output.clear();
        }
        else if (multi && output.empty() && out == 0xff)
            read_sector();
    }

  public:
    void load(const char *path, std::string_view fault)
    {
        file.open(path, std::ios::binary | std::ios::ate);
        const auto bytes = file.tellg();
        if (bytes < 524288 || bytes % 524288 || bytes > int64_t(1) << 41)
            throw std::runtime_error("Expected an SDHC image in 512 KiB units");
        sectors = bytes / 512;
        // Flip one data bit at a selected LBA or unplug after N writes.
        if (fault.substr(0, 5) == "read:")
            corrupt_read = std::stoull(std::string(fault.substr(5)));
        else if (fault.substr(0, 6) == "error:")
            read_error = std::stoull(std::string(fault.substr(6)));
        else if (fault.substr(0, 6) == "write:")
            corrupt_write = std::stoull(std::string(fault.substr(6)));
        else if (fault == "low")
            stuck = true;
        else if (fault.substr(0, 5) == "slow:")
        {
            write_busy = std::stoul(std::string(fault.substr(5)));
            read_delay = write_busy / 4;
        }
        else if (!fault.empty())
            remove_at = std::stoull(std::string(fault));
    }
    bool sample(bool reset, bool cs, bool clk, bool mosi, bool flash_cs)
    {
        if (reset || cs)
        {
            if (!reset && !high && clk && mosi)
            {
                ++idle;
                if (idle >= 74)
                    removed = false;
            }
            bits = remaining = write_pos = 0;
            multi = writing = false;
            output.clear();
            high = clk;
            out = 0xff;
            return true;
        }
        if (!flash_cs)
            throw std::runtime_error("Both SPI selects asserted");
        if (stuck)
            return false;
        if (!sectors || removed)
            return true;
        if (!high && clk)
        {
            in = (in << 1) | mosi;
            if (++bits == 8)
                receive(in);
        }
        if (high && !clk && bits == 8)
        {
            bits = 0;
            out = 0xff;
            if (!output.empty())
            {
                out = output.front();
                output.pop_front();
            }
        }
        high = clk;
        return bits < 8 && (out & (128u >> bits));
    }
    void report() const
    {
        if (unplugged)
            std::fprintf(stderr, "SD removed\n");
        std::fprintf(stderr, "SD reads %llu writes %llu changed %zu\n",
                     (unsigned long long)reads, (unsigned long long)writes,
                     changed.size());
    }
};
