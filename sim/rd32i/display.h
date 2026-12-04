#pragma once

#include <cstdint>
#include <vector>

#ifdef RD32I_FRAMEBUFFER_WINDOW
#include <memory>
#endif

struct ImageSize
{
    uint32_t width, height;

    bool matches(const std::vector<uint8_t> &pixels) const;
};

bool write_ppm(const char *path, ImageSize size,
               const std::vector<uint8_t> &pixels);

#ifdef RD32I_FRAMEBUFFER_WINDOW
class FramebufferWindow
{
  public:
    FramebufferWindow(ImageSize size, bool lcd);
    ~FramebufferWindow();
    bool is_open() const;
    bool poll_events();
    bool wants_frame();
    bool show(const std::vector<uint8_t> &pixels);
    void wait_until_closed();

  private:
    struct App;
    const ImageSize size;
    std::unique_ptr<App> app;
};
#endif
