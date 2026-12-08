#include "rom_image.h"
#include "verilated_sram.h"
#include <array>
#include <charconv>
#include <cinttypes>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <string>
#include <string_view>

static constexpr size_t frame_bytes = 320 * 200;

#ifdef DOOM_INDEX_TEXEL_METRICS
struct TexelMetrics
{
    void sample(const Vrisc_doom_soc &soc)
    {
        // Include the first edge sampling a busy STATUS and exclude the edge
        // that accepts the next idle STATUS read.
        if (soc.sim_texel_status_poll)
            fence_active = soc.sim_texel_busy;
        busy_clocks += soc.sim_texel_busy;
        fence_wait_clocks += fence_active;
        submit_stall_clocks += soc.sim_texel_submit_stall;
        for (size_t owner = 0; owner < sram_grants.size(); ++owner)
            sram_grants[owner] += (soc.sim_sram_grants >> owner) & 1u;
    }

    void print_marker_counters() const
    {
        std::printf(",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64
                    ",%" PRIu64,
                    busy_clocks, fence_wait_clocks, submit_stall_clocks,
                    sram_grants[0], sram_grants[1], sram_grants[2]);
    }

    uint64_t busy_clocks = 0, fence_wait_clocks = 0, submit_stall_clocks = 0;
    std::array<uint64_t, 3> sram_grants{}; // CPU, DMA, TP0
    bool fence_active = false;
};
#endif

template <typename T>
static bool parse_unsigned(std::string_view argument, T &value)
{
    const auto end = argument.data() + argument.size();
    const auto result = std::from_chars(argument.data(), end, value);
    return result.ec == std::errc{} && result.ptr == end;
}

static bool capture(const VerilatedSram &sram, size_t offset,
                    const std::filesystem::path &directory, unsigned frame)
{
    const auto path = directory / ("frame-" + std::to_string(frame) + ".idx");
    std::array<uint8_t, frame_bytes> pixels;
    for (size_t i = 0; i < pixels.size(); ++i)
        pixels[i] = sram[offset + i];

    std::ofstream file(path, std::ios::binary);
    file.write(reinterpret_cast<const char *>(pixels.data()), pixels.size());
    file.close();
    if (!file)
        std::fprintf(stderr, "Cannot write frame %u to %s\n", frame,
                     path.string().c_str());
    return static_cast<bool>(file);
}

int main(int argc, char **argv)
{
    unsigned frames;
    uint64_t cycle_limit;
    uint32_t ready_pc, completed_pc, failed_pc, framebuffer;
    const bool require_completion =
        argc == 10 && std::string_view(argv[9]) == "--require-completion";
    if ((argc != 9 && !require_completion) ||
        !parse_unsigned(argv[3], frames) || frames == 0 ||
        !parse_unsigned(argv[4], cycle_limit) || cycle_limit == 0 ||
        !parse_unsigned(argv[5], ready_pc) ||
        !parse_unsigned(argv[6], completed_pc) ||
        !parse_unsigned(argv[7], failed_pc) ||
        !parse_unsigned(argv[8], framebuffer))
    {
        std::fputs("Usage: doom_index_bench ROM CAPTURE_DIR FRAME_COUNT "
                   "CYCLE_LIMIT READY_PC COMPLETED_PC FAILED_PC FRAMEBUFFER "
                   "[--require-completion]\n"
                   "Pass PC and framebuffer addresses in decimal.\n",
                   stderr);
        return 1;
    }
    if (framebuffer < RD32I_SRAM_BASE ||
        uint64_t{framebuffer - RD32I_SRAM_BASE} + frame_bytes > RD32I_SRAM_SIZE)
    {
        std::fputs("Indexed framebuffer exceeds SRAM\n", stderr);
        return 1;
    }
    const auto rom = load_rom(argv[1], RD32I_ROM_SIZE);
    if (rom.empty())
        return 1;

    const std::filesystem::path directory(argv[2]);
    const size_t frame_offset = framebuffer - RD32I_SRAM_BASE;
    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_soc soc(&context);
    soc.rx = 1;
    soc.spi_miso = 0;
    const VerilatedSram sram(soc);

#ifdef DOOM_INDEX_TEXEL_METRICS
    TexelMetrics texel_metrics;
#endif
    uint64_t retired = 0;
    unsigned frame = 0;
    uint64_t cycle = 0;
    for (; cycle < cycle_limit; ++cycle)
    {
        soc.reset = cycle < 2;
        soc.clk = 0;
        soc.eval();
        const auto word = soc.rom_address / 4;
        soc.rom_data = word < rom.size() ? rom[word] : 0;
        const bool retiring = !soc.reset && soc.retire_valid;
        const uint32_t pc = soc.retire_pc;
#ifdef DOOM_INDEX_TEXEL_METRICS
        if (!soc.reset)
            texel_metrics.sample(soc);
#endif
        soc.clk = 1;
        soc.eval();

        if (soc.halted || (retiring && pc == failed_pc))
        {
            std::fprintf(stderr,
                         "Doom benchmark failed at cycle %" PRIu64
                         " after %u frames\n",
                         cycle + 1, frame);
            return 1;
        }
        if (!retiring)
            continue;
        ++retired;
        if (pc == completed_pc)
        {
            if (frame == frames)
                break;
            std::fprintf(stderr, "Doom benchmark ended after %u of %u frames\n",
                         frame, frames);
            return 1;
        }
        if (pc != ready_pc)
            continue;
        if (frame == frames)
        {
            std::fputs("Doom benchmark submitted an extra frame\n", stderr);
            return 1;
        }

        // The retired marker follows the stores for the completed frame.
        ++frame;
        if (!capture(sram, frame_offset, directory, frame))
            return 1;
        std::printf("%" PRIu64 ",%" PRIu64, cycle + 1, retired);
#ifdef DOOM_INDEX_TEXEL_METRICS
        texel_metrics.print_marker_counters();
#endif
        std::putchar('\n');
        if (frame == frames && !require_completion)
            break;
    }

    if (cycle == cycle_limit)
    {
        std::fprintf(stderr,
                     "Doom benchmark timed out after %" PRIu64
                     " clocks (%u of %u frames)\n",
                     cycle_limit, frame, frames);
        return 1;
    }
    soc.final();
    return std::fflush(stdout) == 0 ? 0 : 1;
}
