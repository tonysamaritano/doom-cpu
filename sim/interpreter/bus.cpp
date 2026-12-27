#include "console_regs.h"
#include "ddr_fill.h"
#include "machine.h"
#include "spi_lcd.h"
#include "texel_pipeline_regs.h"
#include <algorithm>
#include <stdexcept>
#include <utility>

namespace rd
{
// SoC aperture selection is separate from register and byte-lane decoding.
static constexpr uint32_t uart_offset_mask = 7, four_word_offset_mask = 15;
static constexpr uint32_t dma_offset_mask = 31, dma_wait_offset = 16;

Bus::Bus(Profile config, std::vector<uint32_t> image, SpiLcd *panel)
    : profile(config), rom(std::move(image)),
      // Only the console has separate DDR code and data windows. Its
      // ordinary RAM vector models the on-chip graphics buffer.
      unused_word(config.data.size ? cold_ddr_word : 0),
      unused_instruction(decode(unused_word, config.features)),
      ram(config.ram.size), data_ram(config.data.size, cold_ddr_byte),
      scratch_ram(config.scratch.size), lcd(panel)
{
    if (rom.size() > config.rom.size / 4)
        rom.resize(config.rom.size / 4);
    code.reserve(rom.size());
    for (uint32_t word : rom)
        code.push_back(decode(word, config.features));
}

static uint32_t slice(uint32_t word, uint32_t address, unsigned width)
{
    word >>= 8 * (address & 3);
    return width == 4 ? word : word & ((1u << (8 * width)) - 1);
}

std::optional<uint32_t> Bus::load_device(uint32_t address, unsigned width)
{
    if (profile.inputs.contains(address))
    {
        if (width != 4 || address != profile.inputs.base)
            return std::nullopt;
        // COUNT is the number of completed edges. A read at COUNT c
        // accepts on edge c + 1 and sees the pins from edge c - 1.
        constexpr uint32_t mask = UINT32_MAX >> (32 - INPUTS_BITS);
        const auto value =
            now > 1 && input_pins ? input_pins(now - 1) & mask : 0u;
        if (input_read)
            input_read(now, value);
        return value;
    }
    if (profile.timer.contains(address))
    {
        if (width != 4)
            return std::nullopt;
        switch (address - profile.timer.base)
        {
        case IRQ_TIMER_COUNT_LO:
            return uint32_t(now);
        case IRQ_TIMER_COUNT_HI:
            return uint32_t(now >> 32);
        case IRQ_TIMER_PENDING:
            return irq_sources();
        case IRQ_TIMER_ENABLE:
            return irq_enable;
        default:
            return std::nullopt;
        }
    }
    if (profile.texel.contains(address))
    {
        if (address - profile.texel.base == TEXEL_PIPELINE_REG_STATUS &&
            width == 4)
            return texel_error ? TEXEL_PIPELINE_STATUS_ERROR : 0u;
        return std::nullopt;
    }
    if (profile.dma.contains(address))
    {
        const uint32_t offset = address & dma_offset_mask;
        if (offset < dma_wait_offset)
        {
            const uint32_t registers[] = {source, dest, count, status};
            return slice(registers[offset / 4], address, width);
        }
        if (offset != dma_wait_offset || width != 4)
            return 0;
        // Keep progressing the same DMA and serial events as normal ticks.
        // The load completes when the peripheral accepts the final byte.
        while (status == Busy)
            advance_dma_event(next_dma_event());
        return status;
    }
    if (profile.uart.contains(address))
    {
        access_serial(SerialAccess::Register);
        const uint32_t offset = address & uart_offset_mask;
        if (offset == IRQ_UART_STATUS)
            return uart_status();
        if (offset == 0 && !rx_queue.empty())
        {
            const auto byte = rx_queue.front();
            rx_queue.pop_front();
            return byte;
        }
        if (offset == 0 && !uart_input.empty())
        {
            const uint8_t byte = uart_input.front();
            uart_input = uart_input.subspan(1);
            return byte;
        }
        return 0;
    }
    if (profile.spi.contains(address))
    {
        const uint32_t offset = address & four_word_offset_mask;
        access_serial(SerialAccess::Register);
        // MISO stays low, as in the RTL LCD harness.
        if (offset == 4)
            return spi_end ? 2 : 1;
        if (offset == 8)
            return spi_control;
        return 0;
    }
    return std::nullopt;
}

uint32_t Bus::uart_status() const
{
    const bool available = !rx_queue.empty() || !uart_input.empty();
    const bool ready = tx_queue.size() < profile.uart_tx_depth;
    const bool idle = profile.uart_tx_depth > 1 && !uart_event;
    return (ready ? IRQ_UART_TX_READY : 0u) |
           (available ? IRQ_UART_RX_VALID : 0u) | rx_errors |
           (idle ? IRQ_UART_TX_IDLE : 0u);
}

uint64_t Bus::rx_irq_delay() const
{
    if (rx_queue.empty() || rx_queue.size() >= profile.uart_rx_trigger ||
        !uart_input.empty())
        return 0;
    // The CPU samples the old interrupt level. A valid arrival on the
    // timeout edge reloads the counter before the next instruction.
    const uint64_t elapsed = now - defer_rx - rx_last;
    const uint64_t limit = uint64_t{20} * profile.clocks_per_bit;
    return elapsed < limit ? limit - elapsed : 0;
}

uint32_t Bus::irq_sources() const
{
    uint32_t sources = timer_due ? IRQ_TIMER : 0;
    if (profile.uart_rx_depth)
    {
        const uint32_t flags = uart_status();
        if (tx_queue.size() <= profile.uart_tx_trigger)
            sources |= IRQ_UART_TX;
        if ((flags & IRQ_UART_RX_VALID) && !rx_irq_delay())
            sources |= IRQ_UART_RX;
        if (flags & (IRQ_UART_OVERRUN | IRQ_UART_FRAMING))
            sources |= IRQ_UART_ERROR;
    }
    return sources;
}

void Bus::schedule_uart(std::string_view bytes, uint64_t first_delay,
                        bool bad_stop)
{
    const uint64_t period = uint64_t{10} * profile.clocks_per_bit;
    if (!first_delay)
        first_delay = period;
    if (!profile.uart.size || !profile.uart_rx_depth || !period ||
        receiving_uart() || bytes.empty() || first_delay >= UINT64_MAX - now ||
        bytes.size() - 1 > (UINT64_MAX - 1 - now - first_delay) / period)
        throw std::invalid_argument("Invalid or overlapping UART burst");
    rx_stream = bytes;
    rx_offset = 0;
    rx_bad_stop = bad_stop;
    rx_next = now + first_delay;
}

void Bus::receive_uart()
{
    if (rx_bad_stop)
        rx_errors |= IRQ_UART_FRAMING;
    else if (rx_queue.size() == profile.uart_rx_depth)
        rx_errors |= IRQ_UART_OVERRUN;
    else
    {
        rx_last = rx_next;
        rx_queue.push_back(static_cast<uint8_t>(rx_stream[rx_offset]));
    }
    if (++rx_offset == rx_stream.size())
        rx_next = UINT64_MAX;
    else
        rx_next += uint64_t{10} * profile.clocks_per_bit;
}

void Bus::advance_serial(uint64_t time)
{
    // The registered comparator samples COUNT before the last tick, even
    // when a blocking serial access advances several ticks in one step.
    if (profile.timer.size && time != now)
        timer_due = time - 1 >= deadline && deadline != UINT64_MAX;
    // Complete intervening frames in timestamp order, including during a
    // stalled store. Only an active CPU step defers the final RX edge.
    while ((spi_end && spi_end <= time) || (uart_event && uart_event <= time))
    {
        if (spi_end && spi_end <= time &&
            (!uart_event || spi_end <= uart_event))
        {
            if (lcd && (spi_control & 1))
            {
                if (const char *error =
                        lcd->transfer_byte(spi_control & 2, spi_byte))
                    throw std::runtime_error(error);
            }
            spi_end = 0;
            continue;
        }
        now = uart_event;
        while (rx_next < now)
            receive_uart();
        if (!uart_loading && uart_output)
            uart_output(uart_byte);
        advance_uart_tx();
    }
    now = time;
    while (rx_next < now || (!defer_rx && rx_next == now && receiving_uart()))
        receive_uart();
}

void Bus::send_uart(uint8_t byte)
{
    tx_queue.push_back(byte);
    if (!uart_event)
        advance_uart_tx();
}

void Bus::advance_uart_tx()
{
    if (tx_queue.empty())
        uart_event = 0;
    else if (profile.uart_tx_depth > 1 && !uart_loading)
    {
        // The queued console transfers the front byte to the shifter
        // one clock after a stop bit or a write to an idle transmitter.
        uart_loading = true;
        uart_event = now + 1;
    }
    else
    {
        uart_loading = false;
        uart_byte = tx_queue.front();
        tx_queue.pop_front();
        uart_event = now + uint64_t{10} * profile.clocks_per_bit;
    }
}

void Bus::send_spi(uint8_t byte)
{
    spi_byte = byte;
    spi_end = now + uint64_t{16} * profile.half_period;
}

uint64_t Bus::transmitter_ready_at(bool uart) const
{
    if (!uart)
        return spi_end ? spi_end : now;
    if (tx_queue.size() < profile.uart_tx_depth)
        return now;
    // A full queue frees a slot on the next load, not on the stop bit.
    return uart_event + (profile.uart_tx_depth > 1 && !uart_loading);
}

void Bus::access_serial(SerialAccess access)
{
    // Resolve an already offered DMA byte before this CPU request when the
    // DMA owns the stalled port or has priority on a fresh offer.
    if (dma_buffered && (dma_holds_serial || prefer_dma))
    {
        advance_serial(transmitter_ready_at(dma_to_uart()));
        transmit_dma_byte();
    }
    if (access != SerialAccess::Register)
    {
        const auto ready =
            transmitter_ready_at(access == SerialAccess::UartTransmit);
        // A stalled CPU store owns the serial bus. DMA can still read SRAM.
        if (ready > now && status == Busy && !dma_buffered)
            buffer_dma_word();
        advance_serial(ready);
    }
    prefer_dma = true;
}

void Bus::advance_devices(uint64_t time)
{
    while (status == Busy && now < time)
    {
        const auto next = next_dma_event();
        if (next > time)
        {
            dma_holds_serial = true;
            break;
        }
        advance_dma_event(next);
    }
    if (time > now)
        advance_serial(time);
}

uint64_t Bus::next_dma_event() const
{
    if (!dma_buffered)
        return now + 1;
    return std::max(now + 1, transmitter_ready_at(dma_to_uart()));
}

void Bus::advance_dma_event(uint64_t time)
{
    advance_serial(time);
    if (dma_buffered)
        transmit_dma_byte();
    else
        buffer_dma_word();
}

uint64_t Bus::skip_poll(uint32_t address, uint32_t expected, uint64_t budget)
{
    // A stable, side-effect-free BUSY read followed by a taken back edge costs
    // two ticks. Stop before the last byte so the CPU can observe DONE or
    // take the DMA interrupt at its normal boundary.
    if (!profile.dma.contains(address) || (address & dma_offset_mask) != 12 ||
        expected != Busy || !can_skip_poll())
        return 0;
    // A byte may have completed on the branch that led here. Its level
    // already matters, even if the next arrival is many ticks away.
    if (interrupt_pending())
        return 0;
    const uint64_t first = std::max(dma_buffered ? uint64_t{1} : uint64_t{2},
                                    spi_end ? spi_end - now : 0);
    const uint64_t period = uint64_t{16} * profile.half_period;
    // The step after COUNT reaches the deadline can enter the handler
    // instead of executing either half of the polling loop.
    if ((irq_enable & IRQ_TIMER) && deadline != UINT64_MAX)
        budget = std::min(budget, deadline > now ? deadline - now : 0);
    // Stop at a receive edge that may raise RX or an error. TX already
    // prevents batching until both the shifter and holding register drain.
    if ((irq_enable & (IRQ_UART_RX | IRQ_UART_ERROR)) && receiving_uart())
        budget = std::min(budget, rx_next - now);
    // A short batch can raise RX even after the sender goes silent.
    if ((irq_enable & IRQ_UART_RX) && !rx_queue.empty())
        budget = std::min(budget, rx_irq_delay());
    const uint64_t ticks =
        std::min(budget, first + (count - 2) * period) & ~uint64_t{1};
    advance_devices(now + ticks);
    return ticks;
}

void Bus::buffer_dma_word()
{
    dma_word = load_ram(source & ~3u, 4);
    dma_buffered = true;
}

void Bus::transmit_dma_byte()
{
    const uint8_t byte = dma_word >> (8 * ((source ^ uint32_t{swap}) & 3));
    if (dma_to_uart())
        send_uart(byte);
    else
        send_spi(byte);
    prefer_dma = dma_holds_serial = false;
    ++source;
    if (--count == 0)
        status = Done;
    if (count == 0 || !(source & 3))
        dma_buffered = false;
}

void Bus::start_dma(uint8_t command)
{
    swap = command & 2;
    dma_buffered = false;
    if (command & 0xfc)
        status = Error;
    else if (count == 0)
        status = Done;
    else
    {
        const bool in_ram =
            profile.ram.contains(source) &&
            count <= profile.ram.size - (source - profile.ram.base);
        const bool aligned = !swap || ((source | count) & 1) == 0;
        const bool valid_dest =
            (profile.spi.size && dest == profile.spi.base) ||
            (profile.uart.size && dest == profile.uart.base);
        status = in_ram && aligned && valid_dest ? Busy : Error;
    }
}

bool Bus::store_texel(uint32_t offset, unsigned width, uint32_t value)
{
    if (width != 4)
        return false;

    switch (offset)
    {
    case TEXEL_PIPELINE_REG_DEST:
        texel.dest = value;
        break;
    case TEXEL_PIPELINE_REG_COUNT:
        texel.count = value;
        break;
    case TEXEL_PIPELINE_REG_POS:
        texel.position = value;
        break;
    case TEXEL_PIPELINE_REG_STEP:
        texel.step = value;
        break;
    case TEXEL_PIPELINE_REG_SOURCE:
        texel.source = value;
        break;
    case TEXEL_PIPELINE_REG_SPAN_GO:
    case TEXEL_PIPELINE_REG_COLUMN_GO:
        texel_error |=
            !draw_texels(texel, offset == TEXEL_PIPELINE_REG_COLUMN_GO, value);
        break;
    case TEXEL_PIPELINE_REG_STATUS:
        if (value & TEXEL_PIPELINE_STATUS_ERROR)
            texel_error = false;
        break;
    default:
        return profile.texel.size == 64 && store_texel_v1(offset, value);
    }
    return true;
}

bool Bus::draw_texels(const TexelRegisters &registers, bool column,
                      uint32_t colormap)
{
    // The SoC instantiates the generated default stride and texture geometry.
    constexpr uint32_t column_stride = TEXEL_PIPELINE_STRIDE;
    constexpr unsigned tile_bits = TEXEL_PIPELINE_SPAN_TILE_BITS;
    constexpr uint32_t tile_mask = (1u << tile_bits) - 1;
    constexpr uint32_t column_mask =
        (1u << TEXEL_PIPELINE_COLUMN_WRAP_BITS) - 1;
    constexpr uint32_t span_last = (1u << (2 * tile_bits)) - 1;
    constexpr uint32_t colormap_last_offset = 255;
    const uint32_t stride = column ? column_stride : 1;
    auto command = registers;
    const uint32_t ram_base = profile.ram.base;
    const uint64_t ram_end = uint64_t{ram_base} + profile.ram.size;
    const uint64_t dest_last =
        uint64_t{command.dest} + uint64_t{command.count} * stride;
    const uint64_t source_last =
        uint64_t{command.source} + (column ? column_mask : span_last);
    const uint64_t colormap_last = uint64_t{colormap} + colormap_last_offset;
    const bool dest_in_ram = command.dest >= ram_base && dest_last < ram_end;
    const bool source_in_ram =
        command.source >= ram_base && source_last < ram_end;
    const bool colormap_in_ram =
        colormap >= ram_base && colormap_last < ram_end;
    const bool colormap_overlaps_dest =
        command.dest <= colormap_last && colormap <= dest_last;

    if (!dest_in_ram || !source_in_ram || !colormap_in_ram ||
        (colormap & colormap_last_offset) || colormap_overlaps_dest)
    {
        return false;
    }

    const uint32_t texture_offset = command.source - ram_base;
    const uint32_t map_offset = colormap - ram_base;
    uint32_t dest_offset = command.dest - ram_base;
    do
    {
        // Span: y from position bits 15 down, x from bits 31 down.
        const uint32_t index =
            column ? (command.position >> 16) & column_mask
                   : ((command.position >> (16 - 2 * tile_bits)) &
                      (tile_mask << tile_bits)) |
                         (command.position >> (32 - tile_bits));
        const uint8_t sample = ram[texture_offset + index];
        ram[dest_offset] = ram[map_offset + sample];
        command.position += command.step;
        dest_offset += stride;
    } while (command.count-- != 0);
    return true;
}

bool Bus::store_device(uint32_t address, unsigned width, uint32_t value)
{
    if (profile.texel.contains(address))
        return store_texel(address - profile.texel.base, width, value);
    if (profile.timer.contains(address))
    {
        if (width != 4)
            return false;
        switch (address - profile.timer.base)
        {
        case IRQ_TIMER_COMPARE_LO:
            staged = value;
            break;
        case IRQ_TIMER_COMPARE_HI:
            deadline = (uint64_t{value} << 32) | staged;
            timer_due = false;
            break;
        case IRQ_TIMER_ENABLE:
            irq_enable = value & (IRQ_TIMER | IRQ_UART_RX | IRQ_UART_TX |
                                  IRQ_UART_ERROR);
            break;
        default:
            return false;
        }
        return true;
    }
    if (profile.uart.contains(address))
    {
        const bool data = (address & uart_offset_mask) == 0;
        access_serial(data ? SerialAccess::UartTransmit
                           : SerialAccess::Register);
        if (data)
            send_uart(static_cast<uint8_t>(value));
        else if ((address & uart_offset_mask) == IRQ_UART_STATUS)
            rx_errors &= ~(value & (IRQ_UART_OVERRUN | IRQ_UART_FRAMING));
    }
    else if (profile.spi.contains(address))
    {
        const uint32_t offset = address & four_word_offset_mask;
        const bool waits_for_spi = offset == 0 || offset == 8;
        access_serial(waits_for_spi ? SerialAccess::SpiTransmitOrControl
                                    : SerialAccess::Register);
        if (!waits_for_spi)
            return true;
        if (offset == 0)
            send_spi(static_cast<uint8_t>(value));
        else
        {
            spi_control = value & 3;
            if (lcd)
            {
                const bool releasing =
                    !(spi_control & 1) && lcd->receiving_frame();
                if (const char *error = lcd->sample(!(spi_control & 1), false,
                                                    spi_control & 2, false))
                    throw std::runtime_error(error);
                yield_requested |= releasing;
            }
        }
    }
    else if (profile.dma.contains(address))
    {
        if (status == Busy || dma_completed_on_cpu_tick)
            return true;
        switch (address & dma_offset_mask)
        {
        case 0:
            if (width == 4)
                source = value;
            break;
        case 4:
            if (width == 4)
                dest = value;
            break;
        case 8:
            if (width == 4)
                count = value;
            break;
        case 12:
            if (value & 1)
                start_dma(static_cast<uint8_t>(value));
            else if ((value & 0xff) == 4)
                status = Idle;
            break;
        }
    }
    else
        return profile.rom.contains(address);
    return true;
}
} // namespace rd
