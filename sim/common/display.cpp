#include "display.h"
#include <cstdio>
#include <fstream>

bool ImageSize::matches(const std::vector<uint8_t> &pixels) const
{
    return width && height && pixels.size() % 3 == 0 &&
           uint64_t{width} * height == pixels.size() / 3;
}

bool write_ppm(const char *path, ImageSize size,
               const std::vector<uint8_t> &pixels)
{
    if (!size.matches(pixels))
    {
        std::fprintf(stderr, "Framebuffer pixel count does not match %u x %u\n",
                     size.width, size.height);
        return false;
    }
    std::ofstream output(path, std::ios::binary);
    output << "P6\n" << size.width << ' ' << size.height << "\n255\n";
    output.write(reinterpret_cast<const char *>(pixels.data()), pixels.size());
    output.close();
    if (output)
        return true;
    std::fprintf(stderr, "Cannot write framebuffer image %s\n", path);
    return false;
}
