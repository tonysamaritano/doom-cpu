#pragma once
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <vector>

inline std::vector<uint32_t> load_rom(const char *path,
                                      std::size_t maximum_bytes)
{
    std::ifstream input(path, std::ios::binary | std::ios::ate);
    const std::streamoff size = input.tellg();
    if (size < 0)
    {
        std::fprintf(stderr, "Cannot read ROM image %s\n", path);
        return {};
    }
    if (size == 0)
    {
        std::fprintf(stderr, "ROM image is empty: %s\n", path);
        return {};
    }
    if (static_cast<uintmax_t>(size) > maximum_bytes)
    {
        std::fprintf(stderr,
                     "ROM image exceeds the %ju-byte profile limit: %s\n",
                     static_cast<uintmax_t>(maximum_bytes), path);
        return {};
    }

    input.seekg(0);
    std::vector<uint32_t> rom;
    rom.reserve((static_cast<size_t>(size) + 3) / 4);
    for (std::streamoff remaining = size; remaining > 0; remaining -= 4)
    {
        unsigned char bytes[4] = {};
        input.read(reinterpret_cast<char *>(bytes),
                   remaining < 4 ? remaining : 4);
        rom.push_back(uint32_t(bytes[0]) | uint32_t(bytes[1]) << 8 |
                      uint32_t(bytes[2]) << 16 | uint32_t(bytes[3]) << 24);
    }
    if (!input || input.peek() != EOF || input.bad())
    {
        std::fprintf(stderr, "Cannot read ROM image %s\n", path);
        return {};
    }
    return rom;
}
