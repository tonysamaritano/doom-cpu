#pragma once
#include <cstdint>

// A reproducible cold DDR state. Every byte is nonzero and an untouched
// word decodes as an illegal instruction. Reset does not refill memory.
inline constexpr uint8_t cold_ddr_byte = 0xa5;
inline constexpr uint32_t cold_ddr_word = cold_ddr_byte * 0x01010101u;
