#pragma once

#include <cstdint>
#include <vector>

#ifdef RD32I_FRAMEBUFFER_WINDOW
#include <memory>
#endif

class Vrisc_doom_soc;

struct Framebuffer
{
    uint32_t address, width, height, stride;

    bool in_sram() const;
    std::vector<uint8_t> snapshot(const Vrisc_doom_soc &soc) const;
    bool write_ppm(const char *path, const std::vector<uint8_t> &pixels) const;
};

#ifdef RD32I_FRAMEBUFFER_WINDOW
class FramebufferWindow
{
  public:
    FramebufferWindow(uint32_t width, uint32_t height, bool lcd);
    ~FramebufferWindow();
    bool is_open() const;
    bool wants_frame();
    bool show(const std::vector<uint8_t> &pixels);
    void wait_until_closed();

  private:
    struct App;
    std::unique_ptr<App> app;
};
#endif
