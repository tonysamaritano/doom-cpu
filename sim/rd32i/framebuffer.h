#pragma once

#include "display.h"

class Vrisc_doom_soc;

struct SramFramebuffer
{
    uint32_t address, stride;
    ImageSize size;

    bool in_sram() const;
    std::vector<uint8_t> snapshot(const Vrisc_doom_soc &soc) const;
};
