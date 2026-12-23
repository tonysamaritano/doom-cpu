#pragma once
#include "instruction.h"

#include <array>
#include <cstdint>
#include <functional>
#include <optional>
#include <span>
#include <string_view>
#include <vector>

class SpiLcd;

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
    Features features;
    Window rom, ram, uart, spi, dma, texel;
    uint32_t clocks_per_bit, half_period;
    // Optional CPU-only RAM. DMA and texel engines still use ram exclusively.
    Window data{}, scratch{};
};

class Bus
{
  public:
    Bus(Profile profile, std::vector<uint32_t> image, SpiLcd *lcd = nullptr);
    const Instruction &instruction(uint32_t pc) const
    {
        const uint32_t i = (pc - profile.rom.base) / 4;
        static constexpr Instruction unmapped{Op::Illegal, 0, 0, 0, 0};
        return i < code.size() ? code[i] : unmapped;
    }
    bool can_skip_poll() const
    {
        return status == Busy && profile.spi.size && dest == profile.spi.base &&
               !uart_end && count > 1;
    }
    uint32_t fetch(uint32_t pc) const
    {
        const uint32_t i = (pc - profile.rom.base) / 4;
        return profile.rom.contains(pc) && i < rom.size() ? rom[i] : 0;
    }
    // The CPU supplies naturally aligned accesses of one, two or four bytes.
    [[gnu::always_inline]] std::optional<uint32_t> load(uint32_t address,
                                                        unsigned width)
    {
        if (const auto *bytes = cpu_ram(address))
            return load_bytes(bytes, width);
        if (profile.rom.contains(address))
        {
            const uint32_t word = fetch(address) >> (8 * (address & 3));
            return width == 4 ? word : word & ((1u << (8 * width)) - 1);
        }
        return load_device(address, width);
    }
    [[gnu::always_inline]] bool store(uint32_t address, unsigned width,
                                      uint32_t value)
    {
        auto *bytes = cpu_ram(address);
        const bool in_texel = !bytes && profile.texel.contains(address);
        if (in_texel)
        {
            if (!store_texel(address - profile.texel.base, width, value))
                return false;
        }
        else if (!bytes && !profile.rom.contains(address) &&
                 !profile.uart.contains(address) &&
                 !profile.spi.contains(address) &&
                 !profile.dma.contains(address))
            return false;
        if (address < watch_end && uint64_t{address} + width > watch_begin)
        {
            watch_hit = {address, width, value};
            yield_requested = true;
        }
        if (bytes)
        {
            for (unsigned i = 0; i < width; ++i)
                bytes[i] = value >> (8 * i);
        }
        else if (!in_texel)
            store_device(address, width, value);
        return true;
    }
    void tick()
    {
        if (spi_end || uart_end || status == Busy)
            advance_devices(now + 1);
    }
    void begin_cpu_step()
    {
        // The CPU's DMA register write and the device's final byte can share
        // this tick. Busy at its start causes the DMA to ignore the write.
        const bool dma_was_busy = status == Busy;
        tick();
        dma_completed_on_cpu_tick = dma_was_busy && status == Done;
    }
    void end_cpu_step()
    {
        dma_completed_on_cpu_tick = false;
    }
    bool interrupt_pending() const
    {
        return status == Done || status == Error;
    }
    uint64_t skip_poll(uint32_t address, uint32_t expected, uint64_t budget);
    bool yield_requested = false;
    // Debug watchpoint: a store overlapping [begin, end) yields to the host.
    struct WatchHit
    {
        uint32_t address = 0, width = 0, value = 0;
    };
    uint32_t watch_begin = 0;
    uint64_t watch_end = 0;
    const std::vector<uint8_t> &memory() const
    {
        return ram;
    }
    std::optional<WatchHit> watch_hit;
    const Profile profile;
    // Already-received UART bytes. The host owns storage until consumed.
    std::span<const uint8_t> uart_input;
    // TX bytes become visible after the character has finished shifting.
    std::function<void(uint8_t)> uart_output;

  private:
    enum class SerialAccess
    {
        Register,
        UartTransmit,
        SpiTransmitOrControl
    };
    uint8_t *cpu_ram(uint32_t address)
    {
        if (profile.ram.contains(address))
            return ram.data() + (address - profile.ram.base);
        if (profile.data.contains(address))
            return data_ram.data() + (address - profile.data.base);
        if (profile.scratch.contains(address))
            return scratch_ram.data() + (address - profile.scratch.base);
        return nullptr;
    }
    static uint32_t load_bytes(const uint8_t *bytes, unsigned width)
    {
        uint32_t result = 0;
        for (unsigned i = 0; i < width; ++i)
            result |= uint32_t{bytes[i]} << (8 * i);
        return result;
    }
    uint32_t load_ram(uint32_t address, unsigned width) const
    {
        return load_bytes(ram.data() + (address - profile.ram.base), width);
    }
    std::optional<uint32_t> load_device(uint32_t address, unsigned width);
    void store_device(uint32_t address, unsigned width, uint32_t value);
    bool store_texel(uint32_t offset, unsigned width, uint32_t value);
    struct TexelRegisters;
    bool draw_texels(const TexelRegisters &command, bool column,
                     uint32_t colormap);
    bool store_texel_v1(uint32_t offset, uint32_t value);
    bool setup_range(uint64_t base, uint32_t bytes,
                     uint32_t alignment = 1) const;
    bool draw_wall(uint32_t source);
    bool draw_plane(uint32_t descriptor);
    void access_serial(SerialAccess access);
    bool dma_to_uart() const
    {
        return profile.uart.size && dest == profile.uart.base;
    }
    void advance_devices(uint64_t time);
    uint64_t next_dma_event() const;
    void advance_dma_event(uint64_t time);
    void advance_serial(uint64_t time);
    uint64_t transmitter_ready_at(bool uart) const;
    void buffer_dma_word();
    void transmit_dma_byte();
    void start_dma(uint8_t command);
    void send_spi(uint8_t byte);
    void send_uart(uint8_t byte);
    std::vector<uint32_t> rom;
    std::vector<Instruction> code;
    std::vector<uint8_t> ram, data_ram, scratch_ram;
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
    bool dma_completed_on_cpu_tick = false;
    bool swap = false, dma_buffered = false;
    bool prefer_dma = false, dma_holds_serial = false;
    uint32_t dma_word = 0;
    struct TexelRegisters
    {
        uint32_t dest, count, position, step, source;
    };
    TexelRegisters texel{};
    struct PlaneRow
    {
        uint32_t height, distance, xstep, ystep;
    };
    std::array<PlaneRow, 200> plane_rows{};
    std::array<uint32_t, 11> wall_context{};
    unsigned wall_words = 0;
    bool wall_started = false;
    uint32_t wall_geometry = 0, wall_scale = 0;
    bool texel_error = false;
};

struct Cpu
{
    enum Csr
    {
        TrapVector,
        TrapPc,
        TrapCause,
        TrapValue,
        InterruptEnable
    };
    explicit Cpu(uint32_t reset_pc) : pc(reset_pc)
    {
    }
    void step(Bus &bus);
    uint64_t run(Bus &bus, uint64_t budget);
    std::array<uint32_t, 32> regs{};
    uint32_t pc;
    std::array<uint32_t, 5> csr{0x100, 0, 0, 0, 0};
    bool active = false, halted = false;

  private:
    const Instruction *execute_step(Bus &bus);
    void execute(Bus &bus, const Instruction &ins);
    void trap(uint32_t cause, uint32_t value);
    bool take_interrupt(const Bus &bus);
};
} // namespace rd
