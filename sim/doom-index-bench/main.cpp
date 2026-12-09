#include "display.h"
#include "rom_image.h"
#include "verilated_sram.h"
#include <array>
#include <charconv>
#include <chrono>
#include <cinttypes>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <string>
#include <string_view>

static constexpr ImageSize frame_size{320, 200};
static constexpr size_t frame_bytes = frame_size.width * frame_size.height;
using IndexedFrame = std::array<uint8_t, frame_bytes>;
using Palette = std::array<std::array<uint8_t, 3>, 256>;

struct DisplayOptions
{
    const char *palette_path = nullptr;
    const char *image_path = nullptr;
    bool window = false;
    bool require_completion = false;
    bool live_stats = false;
};

static bool parse_display_options(int argc, char **argv,
                                  DisplayOptions &options)
{
    for (int i = 9; i < argc; ++i)
    {
        const std::string_view arg = argv[i];
        if (arg == "--require-completion" && !options.require_completion)
            options.require_completion = true;
        else if (arg == "--live-stats" && !options.live_stats)
            options.live_stats = true;
        else if (arg == "--framebuffer-window" && !options.window)
            options.window = true;
        else if (arg == "--palette" && !options.palette_path && i + 1 < argc)
            options.palette_path = argv[++i];
        else if (arg == "--framebuffer-out" && !options.image_path &&
                 i + 1 < argc)
            options.image_path = argv[++i];
        else
            return false;
    }
    return (options.window || options.image_path) ==
           (options.palette_path != nullptr);
}

static bool load_palette(const char *path, Palette &palette)
{
    std::ifstream file(path, std::ios::binary);
    if (file.read(reinterpret_cast<char *>(palette.data()), sizeof(palette)) &&
        file.peek() == std::char_traits<char>::eof() && !file.bad())
        return true;
    std::fprintf(stderr, "Expected a 768-byte RGB palette at %s\n", path);
    return false;
}

static void colorize(const IndexedFrame &indices, const Palette &palette,
                     std::vector<uint8_t> &pixels)
{
    pixels.clear();
    pixels.reserve(frame_bytes * 3);
    for (uint8_t index : indices)
    {
        const auto &color = palette[index];
        pixels.insert(pixels.end(), color.begin(), color.end());
    }
}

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
#ifdef DOOM_INDEX_TP1_METRICS
        pixel_clocks += soc.sim_texel_pixel_busy;
        setup_clocks += soc.sim_texel_setup_busy;
#endif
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
#ifdef DOOM_INDEX_TP1_METRICS
        std::printf(",%" PRIu64 ",%" PRIu64, pixel_clocks, setup_clocks);
#endif
    }

    uint64_t busy_clocks = 0, fence_wait_clocks = 0, submit_stall_clocks = 0;
    std::array<uint64_t, 3> sram_grants{}; // CPU, DMA, TP0
#ifdef DOOM_INDEX_TP1_METRICS
    uint64_t pixel_clocks = 0, setup_clocks = 0;
#endif
    bool fence_active = false;
};
#endif

struct LiveStats
{
    using Clock = std::chrono::steady_clock;
    struct Marker
    {
        uint64_t frame, clocks, retired, busy_clocks;
        Clock::time_point time;
    };

    bool sample(uint64_t frame, uint64_t clocks, uint64_t retired,
                uint64_t busy_clocks)
    {
        latest = {frame, clocks, retired, busy_clocks, Clock::now()};
        if (frame == 1)
            baseline = latest;
        return latest.time - baseline.time < std::chrono::seconds(1) || flush();
    }

    bool flush()
    {
        if (latest.frame == baseline.frame)
            return true;

        const double clocks = latest.clocks - baseline.clocks;
        const double frames = latest.frame - baseline.frame;
        const double retired = latest.retired - baseline.retired;
        const double seconds =
            std::chrono::duration<double>(latest.time - baseline.time).count();
        const double clocks_per_frame = clocks / frames;
        if (!printed_header)
        {
#ifdef DOOM_INDEX_TP1_METRICS
            constexpr const char *busy_label = "TP1 busy";
#else
            constexpr const char *busy_label = "TP0 busy";
#endif
            std::printf("%8s %14s %8s %14s %10s %10s\n", "Frame",
                        "Clocks/frame", "CPI", "MHz @ 35 fps", busy_label,
                        "Host fps");
            printed_header = true;
        }
        std::printf("%8" PRIu64 " %14.0f %8.3f %14.2f", latest.frame,
                    clocks_per_frame, clocks / retired,
                    clocks_per_frame * 35 / 1'000'000);
#ifdef DOOM_INDEX_TEXEL_METRICS
        const double busy = latest.busy_clocks - baseline.busy_clocks;
        std::printf(" %9.1f%%", busy / clocks * 100);
#else
        std::printf(" %10s", "-");
#endif
        std::printf(" %10.2f\n", frames / seconds);
        baseline = latest;
        return std::fflush(stdout) == 0;
    }

    Marker baseline{}, latest{};
    bool printed_header = false;
};

template <typename T>
static bool parse_unsigned(std::string_view argument, T &value)
{
    const auto end = argument.data() + argument.size();
    const auto result = std::from_chars(argument.data(), end, value);
    return result.ec == std::errc{} && result.ptr == end;
}

static bool capture(const IndexedFrame &pixels,
                    const std::filesystem::path &directory, uint64_t frame)
{
    const auto path = directory / ("frame-" + std::to_string(frame) + ".idx");
    std::ofstream file(path, std::ios::binary);
    file.write(reinterpret_cast<const char *>(pixels.data()), pixels.size());
    file.close();
    if (!file)
        std::fprintf(stderr, "Cannot write frame %" PRIu64 " to %s\n", frame,
                     path.string().c_str());
    return static_cast<bool>(file);
}

int main(int argc, char **argv)
{
    uint64_t frames, cycle_limit;
    uint32_t ready_pc, completed_pc, failed_pc, framebuffer;
    DisplayOptions options;
    if (argc < 9 || !parse_unsigned(argv[3], frames) ||
        !parse_unsigned(argv[4], cycle_limit) ||
        !parse_unsigned(argv[5], ready_pc) ||
        !parse_unsigned(argv[6], completed_pc) ||
        !parse_unsigned(argv[7], failed_pc) ||
        !parse_unsigned(argv[8], framebuffer) ||
        !parse_display_options(argc, argv, options))
    {
        std::fputs(
            "Usage: doom_index_bench ROM CAPTURE_DIR FRAME_COUNT "
            "CYCLE_LIMIT READY_PC COMPLETED_PC FAILED_PC FRAMEBUFFER "
            "[--require-completion] [--live-stats] [--palette PALETTE.rgb "
            "[--framebuffer-window] [--framebuffer-out IMAGE.ppm]]\n"
            "Pass PC and framebuffer addresses in decimal. Use 0 for "
            "an unlimited frame or cycle count and - for CAPTURE_DIR "
            "to skip indexed captures.\n",
            stderr);
        return 1;
    }
    if (framebuffer < RD32I_SRAM_BASE ||
        uint64_t{framebuffer - RD32I_SRAM_BASE} + frame_bytes > RD32I_SRAM_SIZE)
    {
        std::fputs("Indexed framebuffer exceeds SRAM\n", stderr);
        return 1;
    }
#ifndef RD32I_FRAMEBUFFER_WINDOW
    if (options.window)
    {
        std::fputs("Framebuffer window requires macOS\n", stderr);
        return 1;
    }
#endif
    Palette palette;
    if (options.palette_path && !load_palette(options.palette_path, palette))
        return 1;
    const auto rom = load_rom(argv[1], RD32I_ROM_SIZE);
    if (rom.empty())
        return 1;

    const std::filesystem::path directory(argv[2]);
    const bool capture_indexed = directory != "-";
    std::vector<uint8_t> pixels;
#ifdef RD32I_FRAMEBUFFER_WINDOW
    std::unique_ptr<FramebufferWindow> window;
    if (options.window)
    {
        window = std::make_unique<FramebufferWindow>(frame_size, false);
        if (!window->is_open())
        {
            std::fputs("Cannot open framebuffer window\n", stderr);
            return 1;
        }
    }
#endif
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
    LiveStats stats;
    uint64_t retired = 0;
    uint64_t frame = 0;
    uint64_t cycle = 0;
    for (; cycle_limit == 0 || cycle < cycle_limit; ++cycle)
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
                         " after %" PRIu64 " frames\n",
                         cycle + 1, frame);
            return 1;
        }
#ifdef RD32I_FRAMEBUFFER_WINDOW
        if (window && cycle % 4096 == 0 && !window->poll_events())
        {
            window.reset();
            break;
        }
#endif
        if (!retiring)
            continue;
        ++retired;
        if (pc == completed_pc)
        {
            if (frames == 0 || frame == frames)
                break;
            std::fprintf(stderr,
                         "Doom benchmark ended after %" PRIu64 " of %" PRIu64
                         " frames\n",
                         frame, frames);
            return 1;
        }
        if (pc != ready_pc)
            continue;
        if (frames != 0 && frame == frames)
        {
            std::fputs("Doom benchmark submitted an extra frame\n", stderr);
            return 1;
        }

        // The retired marker follows the stores for the completed frame.
        ++frame;
        const bool save_image =
            options.image_path &&
            (options.window || frames == 0 || frame == frames);
        bool show_image = false;
#ifdef RD32I_FRAMEBUFFER_WINDOW
        show_image = static_cast<bool>(window);
#endif
        if (capture_indexed || save_image || show_image)
        {
            IndexedFrame indices;
            for (size_t i = 0; i < indices.size(); ++i)
                indices[i] = sram[frame_offset + i];
            if (capture_indexed && !capture(indices, directory, frame))
                return 1;
            if (save_image || show_image)
                colorize(indices, palette, pixels);
#ifdef RD32I_FRAMEBUFFER_WINDOW
            if (window && !window->show(pixels))
                return 1;
#endif
        }
        if (options.live_stats)
        {
            uint64_t busy_clocks = 0;
#ifdef DOOM_INDEX_TEXEL_METRICS
            busy_clocks = texel_metrics.busy_clocks;
#endif
            if (!stats.sample(frame, cycle + 1, retired, busy_clocks))
                return 1;
        }
        else
        {
            std::printf("%" PRIu64 ",%" PRIu64, cycle + 1, retired);
#ifdef DOOM_INDEX_TEXEL_METRICS
            texel_metrics.print_marker_counters();
#endif
            std::putchar('\n');
        }
        if (frames != 0 && frame == frames && !options.require_completion)
            break;
    }

    if (cycle_limit != 0 && cycle == cycle_limit)
    {
        std::fprintf(stderr,
                     "Doom benchmark timed out after %" PRIu64
                     " clocks after %" PRIu64 " frames\n",
                     cycle_limit, frame);
        return 1;
    }
    soc.final();
    if ((options.live_stats && !stats.flush()) || std::fflush(stdout) != 0 ||
        (options.image_path && !pixels.empty() &&
         !write_ppm(options.image_path, frame_size, pixels)))
        return 1;
#ifdef RD32I_FRAMEBUFFER_WINDOW
    if (window)
        window->wait_until_closed();
#endif
    return 0;
}
