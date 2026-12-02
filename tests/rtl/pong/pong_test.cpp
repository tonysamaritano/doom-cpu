#include "Vpong.h"
#include "verilated_cov.h"

#include <algorithm>
#include <array>
#include <cstdlib>
#include <filesystem>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>

namespace
{

constexpr int ready = 0;
constexpr int playing = 1;
constexpr int game_over = 2;
constexpr int wall = 1 << 0;
constexpr int left_paddle = 1 << 1;
constexpr int right_paddle = 1 << 2;
constexpr int bumper = 1 << 3;
constexpr int left_point = 1 << 4;
constexpr int right_point = 1 << 5;
constexpr int match_won = 1 << 6;
constexpr int total_width = 400;
constexpr int total_height = 200;
constexpr int clocks_per_frame = total_width * total_height;

#define CHECK(expression)                                                      \
    do                                                                         \
    {                                                                          \
        if (!(expression))                                                     \
        {                                                                      \
            throw std::runtime_error(std::string(__func__) + ":" +             \
                                     std::to_string(__LINE__) +                \
                                     ": expected " #expression);               \
        }                                                                      \
    } while (false)

class Simulation
{
  public:
    VerilatedContext context;
    Vpong dut{&context};

    Simulation()
    {
        dut.clk = 0;
        dut.reset = 0;
        dut.start = 0;
        setPaddles(0, 0);
        dut.eval();
        reset();
    }

    void clock()
    {
        dut.clk = 1;
        dut.eval();
        dut.clk = 0;
        dut.eval();
    }

    void reset()
    {
        dut.reset = 1;
        clock();
        dut.reset = 0;
    }

    void findFrameTick()
    {
        for (int i = 0; i < clocks_per_frame && !dut.frame_tick; ++i)
        {
            clock();
        }
        CHECK(dut.frame_tick);
    }

    void frame()
    {
        findFrameTick();
        clock();
    }

    void pressStart()
    {
        dut.start = 1;
        clock();
        dut.start = 0;
        clock();
    }

    void setPaddles(int left, int right)
    {
        dut.left_up = left < 0;
        dut.left_down = left > 0;
        dut.right_up = right < 0;
        dut.right_down = right > 0;
    }

    int rgb() const
    {
        return (dut.red << 16) | (dut.green << 8) | dut.blue;
    }

    void checkPixel(int x, int y, int expected)
    {
        const int target = total_width * y + x;
        const int current = total_width * dut.pixel_y + dut.pixel_x;
        for (int i = 0;
             i < (target - current + clocks_per_frame) % clocks_per_frame; ++i)
        {
            clock();
        }
        CHECK(dut.pixel_x == x && dut.pixel_y == y);
        if (rgb() != expected)
        {
            std::ostringstream error;
            error << "pixel (" << x << ", " << y << "): expected #" << std::hex
                  << expected << ", observed #" << rgb();
            throw std::runtime_error(error.str());
        }
    }
};

void checkInitialState(const Simulation &sim)
{
    const auto &dut = sim.dut;
    CHECK(dut.pixel_x == 0 && dut.pixel_y == 0);
    CHECK(dut.game_state == ready);
    CHECK(dut.left_score == 0 && dut.right_score == 0);
    CHECK(dut.left_paddle_y == 90 && dut.right_paddle_y == 90 &&
          dut.bumper_y == 90);
    CHECK(dut.ball_x == 174 && dut.ball_y == 90);
    CHECK(dut.game_events == 0);
}

void testVideo(Simulation &sim)
{
    auto &dut = sim.dut;
    checkInitialState(sim);
    unsigned active_pixels = 0;
    unsigned frame_ticks = 0;
    for (int y = 0; y < total_height; ++y)
    {
        for (int x = 0; x < total_width; ++x)
        {
            CHECK(dut.pixel_x == x && dut.pixel_y == y);
            CHECK(dut.video_active == (x < 320 && y < 180));
            CHECK(dut.hsync == (x < 336 || x >= 368));
            CHECK(dut.vsync == (y < 184 || y >= 188));
            CHECK(dut.frame_tick == (x == 399 && y == 199));
            active_pixels += dut.video_active;
            frame_ticks += dut.frame_tick;
            if (!dut.video_active)
            {
                CHECK(sim.rgb() == 0);
            }
            sim.clock();
        }
    }
    CHECK(active_pixels == 320 * 180);
    CHECK(frame_ticks == 1);
    CHECK(dut.pixel_x == 0 && dut.pixel_y == 0);

    sim.reset();
    sim.checkPixel(10, 0, 0x415970);
    sim.checkPixel(136, 8, 0x263545);
    sim.checkPixel(158, 8, 0xffbb68);
    sim.checkPixel(176, 8, 0x263545);
    sim.checkPixel(4, 20, 0x172935);
    sim.checkPixel(159, 20, 0x101922);
    sim.checkPixel(316, 20, 0x1a263d);
    sim.checkPixel(159, 24, 0x2a4150);
    sim.checkPixel(200, 24, 0x121d27);
    sim.checkPixel(12, 90, 0x57e8b5);
    sim.checkPixel(158, 90, 0xffbb68);
    sim.checkPixel(174, 90, 0xfff1d6);
    sim.checkPixel(302, 90, 0x63b7ff);
    sim.checkPixel(20, 179, 0x415970);

    // Reset must return to the first pixel even halfway through a frame.
    sim.reset();
    checkInitialState(sim);
    sim.pressStart();
    CHECK(dut.game_state == ready);
    sim.frame();
    CHECK(dut.game_state == playing);
    sim.checkPixel(158, 8, 0x57e8b5);
}

void testControls(Simulation &sim)
{
    auto &dut = sim.dut;
    checkInitialState(sim);
    sim.setPaddles(-1, 1);
    sim.findFrameTick();
    CHECK(dut.left_paddle_y == 90 && dut.right_paddle_y == 90 &&
          dut.bumper_y == 90);
    sim.clock();
    CHECK(dut.left_paddle_y == 87 && dut.right_paddle_y == 93 &&
          dut.bumper_y == 92);

    for (int i = 0; i < 30; ++i)
    {
        sim.frame();
    }
    CHECK(dut.left_paddle_y == 14 && dut.right_paddle_y == 165);
    CHECK(dut.bumper_y == 152);
    sim.frame();
    CHECK(dut.bumper_y == 154);
    sim.frame();
    CHECK(dut.bumper_y == 155);
    sim.frame();
    CHECK(dut.bumper_y == 153);

    dut.left_down = 1;
    dut.right_up = 1;
    sim.frame();
    CHECK(dut.left_paddle_y == 14 && dut.right_paddle_y == 165);

    sim.setPaddles(1, -1);
    for (int i = 0; i < 63; ++i)
    {
        sim.frame();
    }
    CHECK(dut.left_paddle_y == 165 && dut.right_paddle_y == 14);
    CHECK(dut.bumper_y == 25);
    sim.frame();
    CHECK(dut.bumper_y == 27);

    sim.setPaddles(0, 0);
    sim.findFrameTick();
    dut.start = 1;
    sim.clock();
    CHECK(dut.game_state == playing && dut.ball_x == 174 && dut.ball_y == 90);
    sim.frame();
    CHECK(dut.ball_x == 177 && dut.ball_y == 88);

    sim.reset();
    dut.start = 0;
    checkInitialState(sim);
    sim.pressStart();
    sim.frame();
    CHECK(dut.game_state == playing);
}

struct Motion
{
    int dx = 3;
    int dy = -2;
};

struct RallyHits
{
    std::array<int, 2> walls{};
    std::array<std::array<int, 3>, 2> paddles{};
    std::array<int, 2> center_directions{};
    std::array<int, 2> bumpers{};
};

int moveToward(int center, int target)
{
    if (target < center - 1)
    {
        return -1;
    }
    return target > center + 1 ? 1 : 0;
}

int interceptY(int x, int y, Motion motion)
{
    const int distance = motion.dx > 0 ? 300 - x : x - 19;
    const int turns = std::max(1, (distance + 2) / 3);
    for (int turn = 0; turn < turns; ++turn)
    {
        y += motion.dy;
        if (y <= 2 || y >= 177)
        {
            y = std::clamp(y, 2, 177);
            motion.dy = -motion.dy;
        }
    }
    return y;
}

void trackFrame(Simulation &sim, Motion &motion, RallyHits &hits)
{
    const int x = sim.dut.ball_x;
    const int y = sim.dut.ball_y;
    const int incoming_dy = motion.dy;
    sim.frame();
    const auto &dut = sim.dut;
    if (dut.game_events & (left_point | right_point))
    {
        return;
    }

    CHECK(dut.game_state == playing);
    CHECK(std::abs(dut.ball_x - x) <= 3 && std::abs(dut.ball_y - y) <= 3);
    CHECK(dut.ball_y >= 2 && dut.ball_y <= 177);
    if (dut.game_events & wall)
    {
        CHECK(dut.ball_y == 2 || dut.ball_y == 177);
        ++hits.walls[dut.ball_y == 177];
    }
    else
    {
        CHECK(dut.ball_y == y + motion.dy);
    }

    if (dut.game_events & (left_paddle | right_paddle))
    {
        const bool right = dut.game_events & right_paddle;
        const int center = right ? dut.right_paddle_y : dut.left_paddle_y;
        CHECK(dut.ball_x == (right ? 300 : 19));
        CHECK(std::abs(dut.ball_y - center) <= 16);
        CHECK((motion.dx > 0) == right);
        motion.dx = -motion.dx;
        if (dut.ball_y < center - 5)
        {
            motion.dy = -3;
            ++hits.paddles[right][0];
        }
        else if (dut.ball_y > center + 5)
        {
            motion.dy = 3;
            ++hits.paddles[right][2];
        }
        else
        {
            motion.dy = motion.dy > 0 ? 1 : -1;
            ++hits.paddles[right][1];
            ++hits.center_directions[incoming_dy > 0];
        }
    }
    else if (dut.game_events & bumper)
    {
        const bool moving_right = motion.dx > 0;
        CHECK(dut.ball_x == (moving_right ? 155 : 164));
        CHECK(std::abs(dut.ball_y - dut.bumper_y) <= 16);
        motion.dx = -motion.dx;
        ++hits.bumpers[moving_right];
    }
    else
    {
        CHECK(dut.ball_x == x + motion.dx);
    }
    if (dut.game_events & wall)
    {
        motion.dy = -incoming_dy;
    }
}

void launch(Simulation &sim)
{
    CHECK(sim.dut.game_state == ready);
    const int serve_x = sim.dut.ball_x;
    sim.pressStart();
    sim.frame();
    CHECK(sim.dut.game_state == playing);
    CHECK(sim.dut.ball_x == serve_x && sim.dut.ball_y == 90);
    CHECK(sim.dut.game_events == 0);
}

void testRally(Simulation &sim)
{
    auto &dut = sim.dut;
    RallyHits hits;
    // Serve with the bumper moving up. Cycle three paddle aim offsets to
    // generate a reproducible rally through all contact regions.
    for (int frame = 0; frame < 56; ++frame)
    {
        sim.frame();
    }
    launch(sim);

    const std::array offsets{-10, 10, 0};
    Motion motion;
    for (int frame = 0; frame < 660; ++frame)
    {
        const bool right = motion.dx > 0;
        const auto &paddle_hits = hits.paddles[right];
        const int contact = paddle_hits[0] + paddle_hits[1] + paddle_hits[2];
        const int y = interceptY(dut.ball_x, dut.ball_y, motion);
        const int target = y + offsets[contact % offsets.size()];
        const int left = moveToward(dut.left_paddle_y, right ? 90 : target);
        const int right_move =
            moveToward(dut.right_paddle_y, right ? target : 90);
        sim.setPaddles(left, right_move);
        trackFrame(sim, motion, hits);
        CHECK(dut.game_state == playing);

        if (hits.walls[0] && hits.walls[1] && hits.bumpers[0] &&
            hits.bumpers[1] && hits.center_directions[0] &&
            hits.center_directions[1] &&
            std::all_of(hits.paddles.begin(), hits.paddles.end(),
                        [](const auto &paddle)
                        {
                            return std::all_of(paddle.begin(), paddle.end(),
                                               [](int count)
                                               {
                                                   return count > 0;
                                               });
                        }))
        {
            return;
        }
    }

    std::cerr << "Rally coverage: walls " << hits.walls[0] << ", "
              << hits.walls[1] << "; bumper sides " << hits.bumpers[0] << ", "
              << hits.bumpers[1] << '\n';
    for (const auto &paddle : hits.paddles)
    {
        std::cerr << "Paddle upper/center/lower: " << paddle[0] << ", "
                  << paddle[1] << ", " << paddle[2] << '\n';
    }
    std::cerr << "Center hits while rising/falling: "
              << hits.center_directions[0] << ", " << hits.center_directions[1]
              << '\n';
    throw std::runtime_error(
        "Expected both walls, both bumper faces, and all paddle hit regions");
}

void finishMatch(Simulation &sim, bool left_wins)
{
    auto &dut = sim.dut;
    RallyHits hits;
    for (int expected = 1; expected <= 5; ++expected)
    {
        Motion motion;
        if (dut.ball_x < 160)
        {
            motion = {-3, 2};
        }
        const bool hold_start = expected == 1 && left_wins;
        if (hold_start)
        {
            dut.start = 1;
            sim.clock();
            sim.frame();
            CHECK(dut.game_state == playing);
        }
        else
        {
            launch(sim);
        }
        for (int frame = 0; frame < 1000 && dut.game_state == playing; ++frame)
        {
            const int y = interceptY(dut.ball_x, dut.ball_y, motion);
            const int miss_target = y < 90 ? 165 : 14;
            const int left =
                moveToward(dut.left_paddle_y, left_wins ? y : miss_target);
            const int right =
                moveToward(dut.right_paddle_y, left_wins ? miss_target : y);
            sim.setPaddles(left, right);
            trackFrame(sim, motion, hits);
        }
        CHECK(dut.game_state == (expected == 5 ? game_over : ready));
        CHECK(dut.left_score == (left_wins ? expected : 0));
        CHECK(dut.right_score == (left_wins ? 0 : expected));
        const int point = left_wins ? left_point : right_point;
        CHECK((dut.game_events & (left_point | right_point | match_won)) ==
              (expected == 5 ? point | match_won : point));
        CHECK(dut.ball_x == (left_wins ? 174 : 146) && dut.ball_y == 90);

        const int color = left_wins ? 0x57e8b5 : 0x63b7ff;
        const int latest_pip =
            left_wins ? 136 - 8 * (expected - 1) : 176 + 8 * (expected - 1);
        sim.checkPixel(latest_pip, 8, color);
        if (expected < 5)
        {
            sim.checkPixel(latest_pip + (left_wins ? -8 : 8), 8, 0x263545);
        }
        if (hold_start)
        {
            sim.frame();
            CHECK(dut.game_state == ready && dut.left_score == 1 &&
                  dut.game_events == 0);
            dut.start = 0;
            sim.clock();
        }
    }

    CHECK(dut.game_state == game_over);
    sim.checkPixel(dut.ball_x, dut.ball_y, 0x121d27);
    // The win state holds until a new Start edge.
    sim.frame();
    CHECK(dut.game_state == game_over);
    CHECK(dut.game_events == 0);
    CHECK((left_wins ? dut.left_score : dut.right_score) == 5);
}

void testScoring(Simulation &sim)
{
    auto &dut = sim.dut;
    finishMatch(sim, true);
    sim.checkPixel(158, 8, 0x57e8b5);

    sim.setPaddles(0, 0);
    sim.pressStart();
    sim.frame();
    checkInitialState(sim);
    finishMatch(sim, false);
    sim.checkPixel(158, 8, 0x63b7ff);
    sim.reset();
    checkInitialState(sim);
}

} // namespace

int main(int argc, char **argv)
{
    if (argc != 3)
    {
        std::cerr << "Usage: pong_test <video|controls|rally|scoring> "
                     "<coverage-file>\n";
        return EXIT_FAILURE;
    }

    try
    {
        std::filesystem::remove(argv[2]);
        Simulation sim;
        constexpr std::array tests{
            std::pair<std::string_view, void (*)(Simulation &)>{"video",
                                                                testVideo},
            std::pair<std::string_view, void (*)(Simulation &)>{"controls",
                                                                testControls},
            std::pair<std::string_view, void (*)(Simulation &)>{"rally",
                                                                testRally},
            std::pair<std::string_view, void (*)(Simulation &)>{"scoring",
                                                                testScoring},
        };
        for (const auto &[name, run] : tests)
        {
            if (name == argv[1])
            {
                run(sim);
                sim.dut.final();
                sim.context.coveragep()->write(argv[2]);
                return EXIT_SUCCESS;
            }
        }
        throw std::runtime_error(std::string("Unknown test scenario: ") +
                                 argv[1]);
    }
    catch (const std::exception &error)
    {
        std::cerr << error.what() << '\n';
        return EXIT_FAILURE;
    }
}
