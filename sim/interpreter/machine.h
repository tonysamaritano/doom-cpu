#pragma once
#include "instruction.h"

#include <array>
#include <cstdint>
#include <deque>
#include <functional>
#include <optional>
#include <span>
#include <string>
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
    Window timer{}, inputs{};
    uint32_t uart_rx_depth = 0;
    uint32_t uart_rx_trigger = 1;
    uint32_t uart_tx_depth = 1, uart_tx_trigger = 0;
};

class Bus
{
  public:
    Bus(Profile profile, std::vector<uint32_t> image, SpiLcd *lcd = nullptr);
    const Instruction &instruction(uint32_t pc) const
    {
        const uint32_t i = (pc - profile.rom.base) / 4;
        static constexpr Instruction unmapped{Op::Illegal, 0, 0, 0, 0};
        if (i < code.size())
            return code[i];
        return profile.rom.contains(pc) ? unused_instruction : unmapped;
    }
    bool can_skip_poll() const
    {
        return status == Busy && profile.spi.size && dest == profile.spi.base &&
               !uart_event && count > 1;
    }
    uint32_t fetch(uint32_t pc) const
    {
        const uint32_t i = (pc - profile.rom.base) / 4;
        if (!profile.rom.contains(pc))
            return 0;
        return i < rom.size() ? rom[i] : unused_word;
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
        if (!bytes && !store_device(address, width, value))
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
        return true;
    }
    void tick()
    {
        begin_cpu_step();
        end_cpu_step();
    }
    bool free_running() const
    {
        return profile.timer.size || profile.inputs.size ||
               profile.uart_rx_depth;
    }
    void begin_cpu_step()
    {
        begin_cpu_step(free_running());
    }
    void begin_cpu_step(bool clocked)
    {
        // The CPU's DMA register write and the device's final byte can share
        // this tick. Busy at its start causes the DMA to ignore the write.
        const bool dma_was_busy = status == Busy;
        if (clocked)
            defer_rx = true;
        if (clocked || spi_end || uart_event || status == Busy)
            advance_devices(now + 1);
        dma_completed_on_cpu_tick = dma_was_busy && status == Done;
    }
    void end_cpu_step(bool clocked = true)
    {
        // RX samples on the same edge as the CPU's access. A pop frees
        // room before an arrival and a new error wins over a clear.
        if (clocked)
        {
            defer_rx = false;
            if (now == rx_next && receiving_uart())
                receive_uart();
        }
        dma_completed_on_cpu_tick = false;
    }
    bool interrupt_pending() const
    {
        return status == Done || status == Error ||
               (irq_enable && (irq_sources() & irq_enable));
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
    // Timed 8N1 frames. Zero delay selects one full character. A bad
    // stop bit discards each affected frame and latches a framing error.
    void schedule_uart(std::string_view bytes, uint64_t first_delay = 0,
                       bool bad_stop = false);
    bool receiving_uart() const
    {
        return rx_next != UINT64_MAX;
    }
    // TX bytes become visible after the character has finished shifting.
    std::function<void(uint8_t)> uart_output;
    // Raw input levels at a CPU edge, numbered from one after reset.
    std::function<uint32_t(uint64_t)> input_pins;
    std::function<void(uint64_t, uint32_t)> input_read;
    uint64_t device_time() const
    {
        return now;
    }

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
    bool store_device(uint32_t address, unsigned width, uint32_t value);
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
    void advance_uart_tx();
    void receive_uart();
    uint64_t rx_irq_delay() const;
    uint32_t uart_status() const;
    uint32_t irq_sources() const;
    std::vector<uint32_t> rom;
    std::vector<Instruction> code;
    uint32_t unused_word;
    Instruction unused_instruction;
    std::vector<uint8_t> ram, data_ram, scratch_ram;
    SpiLcd *lcd;
    uint64_t now = 0, spi_end = 0, uart_event = 0;
    uint64_t deadline = UINT64_MAX;
    uint32_t staged = UINT32_MAX, irq_enable = 0;
    bool timer_due = false;
    uint8_t spi_control = 0, spi_byte = 0, uart_byte = 0;
    bool uart_loading = false;
    std::deque<uint8_t> tx_queue;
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
    uint64_t rx_next = UINT64_MAX, rx_last = 0;
    std::string rx_stream;
    size_t rx_offset = 0;
    bool rx_bad_stop = false, defer_rx = false;
    std::deque<uint8_t> rx_queue;
    uint32_t rx_errors = 0;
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
    template <bool Clocked> uint64_t run_steps(Bus &bus, uint64_t budget);
    const Instruction *execute_step(Bus &bus, bool clocked);
    void execute(Bus &bus, const Instruction &ins);
    void trap(uint32_t cause, uint32_t value);
    bool take_interrupt(const Bus &bus);
};
} // namespace rd
