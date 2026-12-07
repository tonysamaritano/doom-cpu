#pragma once

#include "Vrisc_doom_soc.h"
#include "Vrisc_doom_soc___024root.h"
#include <array>
#include <cstddef>
#include <cstdint>

class VerilatedSram
{
  public:
    explicit VerilatedSram(const Vrisc_doom_soc &soc)
        : lanes_{
              &soc.rootp
                   ->risc_doom_soc__DOT__with_sram0__DOT__ram__DOT__byte_lane__BRA__0__KET____DOT__mem
                       [0],
              &soc.rootp
                   ->risc_doom_soc__DOT__with_sram0__DOT__ram__DOT__byte_lane__BRA__1__KET____DOT__mem
                       [0],
              &soc.rootp
                   ->risc_doom_soc__DOT__with_sram0__DOT__ram__DOT__byte_lane__BRA__2__KET____DOT__mem
                       [0],
              &soc.rootp
                   ->risc_doom_soc__DOT__with_sram0__DOT__ram__DOT__byte_lane__BRA__3__KET____DOT__mem
                       [0],
          }
    {
    }

    uint8_t operator[](size_t offset) const
    {
        return lanes_[offset % lanes_.size()][offset / lanes_.size()];
    }

  private:
    std::array<const uint8_t *, 4> lanes_;
};
