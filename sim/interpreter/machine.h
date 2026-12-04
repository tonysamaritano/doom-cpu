#pragma once
#include "spi_lcd.h"
#include <array>
#include <cstdint>
#include <functional>
#include <string_view>
#include <vector>

namespace rd
{
struct Window
{
    uint32_t base, size;
    bool contains(uint32_t address) const
    {
        return address >= base && address - base < size;
    }
};

struct Profile
{
    std::string_view name;
    bool multiply;
    Window rom, ram, uart, spi, dma;
    uint32_t clocks_per_bit, half_period;
};

class Bus
{
  public:
    Bus(Profile profile, std::vector<uint32_t> image, SpiLcd *lcd = nullptr);
    uint32_t fetch(uint32_t pc) const;
    uint32_t load(uint32_t address, unsigned size) const;
    void store(uint32_t address, unsigned size, uint32_t value);
    void tick();
    const Profile profile;
    // TX bytes become visible after the character has finished shifting.
    std::function<void(uint8_t)> uart_output;

  private:
    void advance(uint64_t time);
    void start_dma(uint8_t command);
    void send_spi(uint8_t byte);
    void send_uart(uint8_t byte);
    void sample(bool clock, bool bit);
    std::vector<uint32_t> rom;
    std::vector<uint8_t> ram;
    SpiLcd *lcd;
    uint64_t now = 0, spi_end = 0, uart_end = 0;
    uint8_t spi_control = 0, spi_byte = 0, uart_byte = 0;
    int queued_uart = -1;
    enum DmaStatus : uint32_t
    {
        Idle = 0,
        Busy = 1,
        Done = 2,
        Error = 4
    };
    uint32_t source = 0, dest = 0, count = 0;
    DmaStatus status = Idle;
    bool swap = false, dma_buffered = false;
    uint32_t dma_word = 0;
};

struct Cpu
{
    enum Csr
    {
        TrapVector,
        TrapPc,
        TrapCause,
        TrapValue
    };
    explicit Cpu(uint32_t reset_pc) : pc(reset_pc)
    {
    }
    void step(Bus &bus);
    std::array<uint32_t, 32> regs{};
    uint32_t pc;
    std::array<uint32_t, 4> csr{0x100, 0, 0, 0};
    bool active = false, halted = false;

  private:
    void trap(uint32_t cause, uint32_t value);
};
} // namespace rd
