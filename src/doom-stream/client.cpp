#include "frame.hpp"
#include "input.h"

#include <SDL.h>
#include <arpa/inet.h>
#include <poll.h>
#ifdef __APPLE__
#include <ifaddrs.h>
#include <net/if.h>
#endif
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <random>
#include <stdexcept>
#include <string>

using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;
using namespace stream;

namespace
{
struct Socket
{
    int fd;
    explicit Socket(int type) : fd(socket(AF_INET, type, 0))
    {
        if (fd < 0)
            throw std::runtime_error(strerror(errno));
#ifdef __APPLE__
        // A VPN may also cover 10/8. Bind traffic to the directly attached
        // /30, including reconnects, or fail before sending any packets.
        ifaddrs *addresses = nullptr;
        unsigned index = 0;
        if (getifaddrs(&addresses) == 0)
        {
            for (auto *it = addresses; it; it = it->ifa_next)
            {
                if (!it->ifa_addr || !it->ifa_netmask ||
                    it->ifa_addr->sa_family != AF_INET ||
                    !(it->ifa_flags & IFF_UP) ||
                    !(it->ifa_flags & IFF_BROADCAST))
                    continue;
                auto ip = [](sockaddr *sa)
                {
                    return ntohl(
                        reinterpret_cast<sockaddr_in *>(sa)->sin_addr.s_addr);
                };
                if (ip(it->ifa_addr) == STREAM_PEER &&
                    ip(it->ifa_netmask) == 0xfffffffc)
                    index = if_nametoindex(it->ifa_name);
            }
            freeifaddrs(addresses);
        }
        if (!index ||
            setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, sizeof(index)) < 0)
        {
            close(fd);
            throw std::runtime_error(
                "Direct Mac Ethernet interface needs 10.0.0.2/30");
        }
#endif
    }
    ~Socket()
    {
        close(fd);
    }
    Socket(const Socket &) = delete;

    void endpoint(bool local, unsigned port)
    {
        sockaddr_in addr{};
        addr.sin_family = AF_INET;
        addr.sin_addr.s_addr = htonl(local ? STREAM_PEER : 0x0a000001);
        addr.sin_port = htons(port);
        auto *sa = reinterpret_cast<sockaddr *>(&addr);
        if ((local ? bind(fd, sa, sizeof(addr))
                   : connect(fd, sa, sizeof(addr))) < 0)
            throw std::runtime_error(
                std::string(local ? "bind 10.0.0.2: " : "connect 10.0.0.1: ") +
                strerror(errno));
    }
};

class Display
{
    SDL_Window *window = nullptr;
    SDL_Renderer *renderer = nullptr;
    SDL_Texture *texture = nullptr;
    std::array<uint16_t, STREAM_WIDTH * STREAM_HEIGHT> colors;
    Clock::time_point start;
    uint32_t last = 0;
    unsigned frames = 0, dropped = 0;

  public:
    const bool pipe;
    Display(bool headless, bool pipe) : pipe(pipe)
    {
        if (headless)
            return;
        if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER))
            throw std::runtime_error(SDL_GetError());
        window = SDL_CreateWindow(
            "RD32IMD", SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, 960, 720,
            SDL_WINDOW_RESIZABLE | SDL_WINDOW_ALLOW_HIGHDPI);
        if (window)
            renderer = SDL_CreateRenderer(window, -1, 0);
        if (renderer)
            texture = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_RGB565,
                                        SDL_TEXTUREACCESS_STREAMING,
                                        STREAM_WIDTH, STREAM_HEIGHT);
        if (!texture || SDL_RenderSetLogicalSize(renderer, STREAM_WIDTH, 240))
            throw std::runtime_error(SDL_GetError());
        SDL_SetRelativeMouseMode(SDL_TRUE);
    }

    ~Display()
    {
        if (texture)
        {
            SDL_DestroyTexture(texture);
            SDL_DestroyRenderer(renderer);
            SDL_DestroyWindow(window);
            SDL_Quit();
        }
    }

    unsigned show(const Frame &frame)
    {
        if (pipe)
        {
            // Local browser bridge. Keep one decoder for live and recorded
            // video, and pass only complete indexed frames to the browser.
            uint32_t number = htonl(frame.number);
            std::array<uint16_t, 256> palette;
            for (size_t i = 0; i < frame.palette.size(); ++i)
                palette[i] = htons(frame.palette[i]);
            if (fwrite(&number, sizeof(number), 1, stdout) != 1 ||
                fwrite(palette.data(), sizeof(palette), 1, stdout) != 1 ||
                fwrite(frame.pixels.data(), 1, frame.pixels.size(), stdout) !=
                    frame.pixels.size() ||
                fflush(stdout))
                throw std::runtime_error("Viewer closed");
            return ++frames;
        }
        if (frames++)
            dropped += frame.number - last - 1;
        else
            start = Clock::now();
        last = frame.number;
        frame.render(colors.data());
        if (texture)
        {
            SDL_Rect area{0, 0, STREAM_WIDTH, 240};
            if (SDL_UpdateTexture(texture, nullptr, colors.data(),
                                  STREAM_WIDTH * 2) ||
                SDL_RenderClear(renderer) ||
                SDL_RenderCopy(renderer, texture, nullptr, &area))
                throw std::runtime_error(SDL_GetError());
            SDL_RenderPresent(renderer);
        }
        if (frames % 175 == 0)
            report();
        return frames;
    }
    void report() const
    {
        if (pipe)
            return;
        double seconds =
            std::chrono::duration<double>(Clock::now() - start).count();
        printf("%u complete frames, %u skipped, %.2f FPS\n", frames, dropped,
               frames > 1 && seconds > 0 ? (frames - 1) / seconds : 0.);
        fflush(stdout);
    }
};

uint32_t bit(unsigned key)
{
    return 1u << key;
}

class Controls
{
    SDL_GameController *pad = nullptr;
    bool focused = true;
    uint32_t keyboard = 0, mouse = 0, controller = 0;
    stream_controls state{};
    uint32_t sequence = 0;
    Clock::time_point next{}, motion{};
    uint32_t last_yaw = 0;
    void update()
    {
        uint32_t held = keyboard | mouse | controller;
        state.toggles ^= held & ~state.held;
        if (held != state.held)
            next = {};
        state.held = held;
    }
    std::array<bool, SDL_NUM_SCANCODES> down{};
    void keys(const SDL_KeyboardEvent &event)
    {
        // SDL's global keyboard state may already include the release of
        // a press still queued in this batch.
        down[event.keysym.scancode] = event.type == SDL_KEYDOWN;
        auto key = [&](int scancode, unsigned action)
        {
            if (down[scancode])
                keyboard |= bit(action);
        };
        keyboard = 0;
        key(SDL_SCANCODE_W, STREAM_FORWARD);
        key(SDL_SCANCODE_UP, STREAM_FORWARD);
        key(SDL_SCANCODE_S, STREAM_BACK);
        key(SDL_SCANCODE_DOWN, STREAM_BACK);
        key(SDL_SCANCODE_A, STREAM_STRAFE_LEFT);
        key(SDL_SCANCODE_D, STREAM_STRAFE_RIGHT);
        key(SDL_SCANCODE_LEFT, STREAM_LEFT);
        key(SDL_SCANCODE_RIGHT, STREAM_RIGHT);
        key(SDL_SCANCODE_SPACE, STREAM_FIRE);
        key(SDL_SCANCODE_E, STREAM_USE);
        key(SDL_SCANCODE_LSHIFT, STREAM_RUN);
        key(SDL_SCANCODE_RSHIFT, STREAM_RUN);
        key(SDL_SCANCODE_LALT, STREAM_STRAFE);
        key(SDL_SCANCODE_ESCAPE, STREAM_MENU);
        key(SDL_SCANCODE_TAB, STREAM_MAP);
        key(SDL_SCANCODE_P, STREAM_PAUSE);
        key(SDL_SCANCODE_RETURN, STREAM_ENTER);
        key(SDL_SCANCODE_BACKSPACE, STREAM_BACKSPACE);
        key(SDL_SCANCODE_Y, STREAM_YES);
        key(SDL_SCANCODE_N, STREAM_NO);
        for (unsigned i = 0; i < 7; ++i)
            key(SDL_SCANCODE_1 + i, STREAM_WEAPON1 + i);
    }
    void gamepad()
    {
        controller = 0;
        if (!pad || !focused)
            return;
        auto bind = [&](bool down, unsigned action)
        {
            if (down)
                controller |= bit(action);
        };
        auto button = [&](SDL_GameControllerButton b)
        {
            return SDL_GameControllerGetButton(pad, b);
        };
        auto axis = [&](SDL_GameControllerAxis a)
        {
            return SDL_GameControllerGetAxis(pad, a);
        };
        bind(button(SDL_CONTROLLER_BUTTON_A) ||
                 axis(SDL_CONTROLLER_AXIS_TRIGGERRIGHT) > 12000,
             STREAM_FIRE);
        bind(button(SDL_CONTROLLER_BUTTON_B), STREAM_USE);
        bind(button(SDL_CONTROLLER_BUTTON_X), STREAM_RUN);
        bind(button(SDL_CONTROLLER_BUTTON_Y), STREAM_MAP);
        bind(button(SDL_CONTROLLER_BUTTON_START), STREAM_MENU);
        bind(button(SDL_CONTROLLER_BUTTON_BACK), STREAM_PAUSE);
        bind(button(SDL_CONTROLLER_BUTTON_DPAD_UP) ||
                 axis(SDL_CONTROLLER_AXIS_LEFTY) < -12000,
             STREAM_FORWARD);
        bind(button(SDL_CONTROLLER_BUTTON_DPAD_DOWN) ||
                 axis(SDL_CONTROLLER_AXIS_LEFTY) > 12000,
             STREAM_BACK);
        bind(button(SDL_CONTROLLER_BUTTON_DPAD_LEFT) ||
                 axis(SDL_CONTROLLER_AXIS_RIGHTX) < -12000,
             STREAM_LEFT);
        bind(button(SDL_CONTROLLER_BUTTON_DPAD_RIGHT) ||
                 axis(SDL_CONTROLLER_AXIS_RIGHTX) > 12000,
             STREAM_RIGHT);
        bind(button(SDL_CONTROLLER_BUTTON_LEFTSHOULDER) ||
                 axis(SDL_CONTROLLER_AXIS_LEFTX) < -12000,
             STREAM_STRAFE_LEFT);
        bind(button(SDL_CONTROLLER_BUTTON_RIGHTSHOULDER) ||
                 axis(SDL_CONTROLLER_AXIS_LEFTX) > 12000,
             STREAM_STRAFE_RIGHT);
    }

  public:
    ~Controls()
    {
        if (pad)
            SDL_GameControllerClose(pad);
    }
    bool poll_events()
    {
        SDL_Event e;
        while (SDL_PollEvent(&e))
        {
            if (e.type == SDL_QUIT ||
                (e.type == SDL_KEYDOWN && e.key.keysym.sym == SDLK_F10))
                return false;
            if (e.type == SDL_CONTROLLERDEVICEADDED && !pad)
                pad = SDL_GameControllerOpen(e.cdevice.which);
            if (e.type == SDL_CONTROLLERDEVICEREMOVED && pad &&
                !SDL_GameControllerGetAttached(pad))
            {
                SDL_GameControllerClose(pad);
                pad = nullptr;
            }
            if (e.type == SDL_WINDOWEVENT)
            {
                if (e.window.event == SDL_WINDOWEVENT_FOCUS_LOST)
                {
                    focused = false;
                    down.fill(false);
                    keyboard = mouse = controller = 0;
                    update();
                }
                if (e.window.event == SDL_WINDOWEVENT_FOCUS_GAINED)
                    focused = true;
            }
            if (!focused)
                continue;
            if (e.type == SDL_KEYUP || e.type == SDL_KEYDOWN)
                keys(e.key);
            if (e.type == SDL_MOUSEBUTTONDOWN || e.type == SDL_MOUSEBUTTONUP)
            {
                uint32_t mask =
                    e.button.button == SDL_BUTTON_LEFT    ? bit(STREAM_FIRE)
                    : e.button.button == SDL_BUTTON_RIGHT ? bit(STREAM_USE)
                                                          : 0;
                mouse = e.type == SDL_MOUSEBUTTONDOWN ? mouse | mask
                                                      : mouse & ~mask;
            }
            if (e.type == SDL_MOUSEMOTION)
                state.yaw += e.motion.xrel * 4u;
            gamepad();
            update();
        }
        return true;
    }
    void send_state(int fd, uint32_t session)
    {
        auto now = Clock::now();
        if (now < next && (last_yaw == state.yaw || now < motion))
            return;
        uint8_t message[STREAM_INPUT_SIZE];
        stream_encode(message, session, sequence++, &state);
        if (send(fd, message, sizeof(message), 0) != sizeof(message))
            throw std::runtime_error(strerror(errno));
        last_yaw = state.yaw;
        motion = now + 28ms;
        next = now + 80ms;
    }
    bool read_state()
    {
        // Each local state includes the press and motion accumulators.
        // Do not renew the board's input lease if the browser stalls.
        uint8_t packet[12];
        if (read(STDIN_FILENO, packet, sizeof(packet)) != sizeof(packet))
            return false;
        state = {stream_read32(packet), stream_read32(packet + 4),
                 stream_read32(packet + 8)};
        next = {};
        return true;
    }
};

void live(Display &display, bool headless)
{
    Socket video(SOCK_DGRAM), input(SOCK_DGRAM), session(SOCK_STREAM);
    int buffer = 256 * 1024;
    if (setsockopt(video.fd, SOL_SOCKET, SO_RCVBUF, &buffer, sizeof(buffer)) <
        0)
        throw std::runtime_error(strerror(errno));
    video.endpoint(true, STREAM_VIDEO);
    input.endpoint(true, 0);
    session.endpoint(true, 0);
    video.endpoint(false, STREAM_VIDEO);
    input.endpoint(false, STREAM_INPUT);
    session.endpoint(false, STREAM_SESSION);
    uint32_t cookie = std::random_device{}();
    uint8_t hello[8] = {'D', 'C', 'S', '1'};
    stream_write32(hello + 4, cookie);
    timeval timeout{5, 0};
    setsockopt(session.fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    uint8_t reply[8];
    if (send(session.fd, hello, sizeof(hello), 0) != sizeof(hello) ||
        recv(session.fd, reply, sizeof(reply), MSG_WAITALL) != sizeof(reply) ||
        std::memcmp(reply, "IDX1", 4) || stream_read32(reply + 4) != cookie)
        throw std::runtime_error("DCS1 handshake failed");
    Receiver receiver(cookie);
    Controls controls;
    pollfd fds[] = {{video.fd, POLLIN, 0},
                    {session.fd, POLLIN, 0},
                    {display.pipe ? STDIN_FILENO : -1, POLLIN, 0}};
    auto deadline = Clock::now() + 5s;
    while (headless || controls.poll_events())
    {
        if (!display.pipe)
            controls.send_state(input.fd, cookie);
        if (poll(fds, 3, 4) < 0)
        {
            if (errno == EINTR)
                continue;
            throw std::runtime_error(strerror(errno));
        }
        if (fds[1].revents)
            break;
        if (fds[2].revents)
        {
            if (!controls.read_state())
                return;
            controls.send_state(input.fd, cookie);
        }
        if (fds[0].revents)
        {
            uint8_t packet[1500];
            ssize_t n = recv(video.fd, packet, sizeof(packet), 0);
            if (n < 0)
                throw std::runtime_error(strerror(errno));
            if (auto *frame = receiver.accept(packet, n))
            {
                // Include both endpoints of 30 seconds at the game tic rate.
                unsigned received = display.show(*frame);
                if (headless && !display.pipe && received == 1 + 30 * 35)
                    return;
                deadline = Clock::now() + 5s;
            }
        }
        if (Clock::now() > deadline)
            throw std::runtime_error(
                "No complete video frame for five seconds");
    }
    if (headless && !display.pipe)
        throw std::runtime_error("Connection closed during the benchmark");
}

void replay(Display &display, const char *path, bool headless)
{
    std::ifstream file(path);
    if (!file)
        throw std::runtime_error("Cannot open MII recording");
    Receiver receiver(0x12345678);
    Controls controls;
    std::string hex;
    unsigned count = 0;
    while (std::getline(file, hex))
    {
        // The RTL recorder includes preamble, Ethernet, IPv4, UDP and FCS.
        constexpr size_t prefix = (8 + 14 + 20 + 8) * 2;
        if (hex.size() < prefix + 8 || hex.size() % 2 || hex.size() > 3100)
            continue;
        uint8_t bytes[1550];
        size_t n = 0;
        auto digit = [](char ch)
        {
            if (ch >= '0' && ch <= '9')
                return ch - '0';
            if (ch >= 'a' && ch <= 'f')
                return ch - 'a' + 10;
            throw std::runtime_error("Bad MII recording");
        };
        for (size_t i = prefix; i < hex.size() - 8; i += 2)
            bytes[n++] = 16 * digit(hex[i]) + digit(hex[i + 1]);
        if (auto *frame = receiver.accept(bytes, n))
        {
            if (!headless && !controls.poll_events())
                break;
            ++count;
            display.show(*frame);
            if (!headless)
                SDL_Delay(28);
        }
    }
    if (!count)
        throw std::runtime_error("No complete simulated frames");
}
} // namespace

int main(int argc, char **argv)
try
{
    bool pipe = argc > 1 && !std::strcmp(argv[1], "--pipe");
    bool headless = pipe || (argc > 1 && !std::strcmp(argv[1], "--headless"));
    int first = headless ? 2 : 1;
    bool offline = argc == first + 2 && !std::strcmp(argv[first], "--replay");
    if (!offline &&
        !(argc == first + 1 && !std::strcmp(argv[first], "doom://10.0.0.1")))
        throw std::runtime_error("usage: doom-stream [--headless] "
                                 "(doom://10.0.0.1 | --replay FILE.mii)");
    Display display(headless, pipe);
    if (offline)
        replay(display, argv[first + 1], headless);
    else
        live(display, headless);
    display.report();
    return 0;
}
catch (const std::exception &error)
{
    fprintf(stderr, "%s\n", error.what());
    return 1;
}
