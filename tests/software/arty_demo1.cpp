#include "profiles.h"
#include "rom_image.h"
#include "soc.h"
#include <algorithm>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace
{
constexpr unsigned frame_count = 5026, pixels = 320 * 200;
constexpr unsigned frame_region = 64 * 1024;
constexpr uint32_t stack_pattern = 0xa5a5a5a5;
static_assert(pixels <= frame_region && frame_region < GRAPHICS_SIZE);
static_assert(STACK_TOP == SCRATCH_BASE + SCRATCH_SIZE && STACK_TOP % 16 == 0);

std::vector<uint8_t> reference(const std::filesystem::path &path, size_t size)
{
    std::ifstream file(path, std::ios::binary);
    std::vector<uint8_t> bytes(size);
    if (!file.read(reinterpret_cast<char *>(bytes.data()), size) ||
        file.peek() != EOF || file.bad())
    {
        std::fprintf(stderr, "Invalid DEMO1 reference %s\n",
                     path.string().c_str());
        std::exit(EXIT_FAILURE);
    }
    return bytes;
}
} // namespace

int main(int argc, char **argv)
{
    if (argc != 4 || (std::string_view(argv[1]) != "cpu" &&
                      std::string_view(argv[1]) != "tp1"))
    {
        std::fputs("Usage: arty-demo1-test cpu|tp1 GUEST.bin REFERENCE_DIR\n",
                   stderr);
        return 1;
    }
    const bool tp1 = std::string_view(argv[1]) == "tp1";
    const std::filesystem::path directory = argv[3];
    const auto hashes = reference(directory / "hashes.bin", frame_count * 4);
    auto image = load_rom(argv[2], ROM0_SIZE);
    if (image.empty())
        return 1;

    // The CPU sees DDR, scratch and graphics. TP1 only sees graphics SRAM.
    const auto *base = rd::find_profile("rd32imd-base");
    if (!base)
    {
        std::fputs("Missing RD32IMD interpreter profile\n", stderr);
        return 1;
    }
    auto profile = *base;
    profile.rom = {ROM0_BASE, ROM0_SIZE};
    profile.ram = {GRAPHICS_BASE, GRAPHICS_SIZE};
    profile.data = {SRAM0_BASE, SRAM0_SIZE};
    profile.scratch = {SCRATCH_BASE, SCRATCH_SIZE};
    profile.uart = {UART0_BASE, UART0_SIZE};
    if (tp1)
        profile.texel = {TP1_BASE, TP1_SIZE};
    rd::Bus bus(profile, std::move(image));
    rd::Cpu cpu(ROM0_BASE);

    // Paint the descending stack once to observe use without tracing stores.
    for (uint32_t p = SCRATCH_BASE; p < STACK_TOP; p += 4)
        if (!bus.store(p, 4, stack_pattern))
        {
            std::fputs("Cannot initialize DEMO1 scratch SRAM\n", stderr);
            return 1;
        }

    std::vector<uint8_t> reply;
    uint64_t stage_stores = 0, stage_bytes = 0;
    size_t length = 0;
    bus.uart_output = [&](uint8_t byte)
    {
        reply.push_back(byte);
        if (reply.size() == length)
            bus.yield_requested = true;
    };
    auto receive = [&](size_t bytes, unsigned frame)
    {
        reply.clear();
        length = bytes;
        // Count CPU uploads after the cold frame. Once the first TP1 write
        // proves the renderer is active, watch only staging SRAM.
        bool submitted = false;
        const bool measure = tp1 && frame > 1;
        bus.watch_begin = measure ? GRAPHICS_BASE + frame_region : TP1_BASE;
        bus.watch_end = tp1 && frame ? TP1_BASE + TP1_SIZE : 0;
        uint64_t remaining = 100'000'000;
        while (remaining && reply.size() < length)
        {
            bus.watch_hit.reset();
            remaining -= cpu.run(bus, remaining);
            if (!bus.watch_hit)
                break;
            const auto store = *bus.watch_hit;
            if (profile.texel.contains(store.address))
            {
                submitted = true;
                bus.watch_end = measure ? GRAPHICS_BASE + GRAPHICS_SIZE : 0;
            }
            else if (profile.ram.contains(store.address))
            {
                ++stage_stores;
                stage_bytes += store.width;
            }
        }
        if (cpu.halted || cpu.active || !bus.uart_input.empty() ||
            reply.size() != length || (tp1 && frame && !submitted))
        {
            std::fprintf(stderr,
                         "DEMO1 frame %u at PC %08x, received %zu/%zu bytes, "
                         "TP1 write %d\n",
                         frame, cpu.pc, reply.size(), length, int(submitted));
            std::exit(EXIT_FAILURE);
        }
        const uint32_t sp = cpu.regs[2];
        if (!profile.scratch.contains(sp) || sp == SCRATCH_BASE ||
            bus.load(SCRATCH_BASE, 4) != stack_pattern)
        {
            std::fprintf(stderr,
                         "DEMO1 frame %u scratch stack error, sp %08x\n", frame,
                         sp);
            std::exit(EXIT_FAILURE);
        }
    };

    receive(6, 0);
    if (!std::equal(reply.begin(), reply.end(), "DEMO1\n"))
    {
        std::fputs("Missing DEMO1 greeting\n", stderr);
        return 1;
    }
    constexpr std::array<uint8_t, 3> start{'V', frame_count & 255,
                                           frame_count >> 8};
    constexpr std::array<uint8_t, 1> ack{'.'};
    bus.uart_input = start;
    for (unsigned frame = 1; frame <= frame_count; ++frame)
    {
        receive(7, frame);
        const unsigned number = reply[1] | (unsigned(reply[2]) << 8);
        if (reply[0] != 'F' || number != frame)
        {
            std::fprintf(stderr, "DEMO1 expected frame %u, got %u\n", frame,
                         number);
            return 1;
        }
        if (!std::equal(reply.begin() + 3, reply.end(),
                        hashes.begin() + 4 * (frame - 1)))
        {
            std::fprintf(stderr, "DEMO1 digest mismatch at frame %u\n", frame);
            return 1;
        }
        if (frame == 1 || frame == 40 || frame == frame_count)
        {
            const auto expected = reference(
                directory / ("frame-" + std::to_string(frame) + ".idx"),
                pixels);
            if (!std::equal(expected.begin(), expected.end(),
                            bus.memory().begin()))
            {
                std::fprintf(stderr, "DEMO1 graphics mismatch at frame %u\n",
                             frame);
                return 1;
            }
        }
        // Stop before the final ACK would enter the board-only counter service.
        if (frame < frame_count)
            bus.uart_input = ack;
    }
    uint32_t lowest = SCRATCH_BASE;
    while (lowest < STACK_TOP && bus.load(lowest, 4) == stack_pattern)
        lowest += 4;
    if (lowest == STACK_TOP)
    {
        std::fputs("DEMO1 did not write the scratch stack\n", stderr);
        return 1;
    }
    std::printf("Deepest changed scratch word is %u bytes below stack top\n",
                STACK_TOP - lowest);
    if (tp1)
    {
        constexpr double intervals = frame_count - 1;
        std::printf("CPU staging per frame after frame 1: %.1f stores, "
                    "%.1f bytes\n",
                    stage_stores / intervals, stage_bytes / intervals);
        // This recording formerly uploaded 122 KiB/frame. Recopying either
        // full wall columns or flats alone exceeds the warm traffic budget.
        if (!stage_stores || stage_bytes > 40ull * 1024 * (frame_count - 1))
        {
            std::fputs("Unexpected DEMO1 texture staging traffic\n", stderr);
            return 1;
        }
    }
    std::printf("Verified %u %s DEMO1 digests and three raw frames\n",
                frame_count, argv[1]);
}
