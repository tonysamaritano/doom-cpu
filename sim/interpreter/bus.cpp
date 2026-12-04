#include "machine.h"
#include "spi_lcd.h"
#include <algorithm>
#include <stdexcept>
#include <utility>

namespace rd
{
Bus::Bus(Profile config, std::vector<uint32_t> image, SpiLcd *panel)
    : profile(config), rom(std::move(image)), ram(config.ram.size), lcd(panel)
{
    code.reserve(rom.size());
    for (uint32_t word : rom)
        code.push_back(decode(word, config.multiply));
}

static uint32_t slice(uint32_t word, uint32_t address, unsigned width)
{
    word >>= 8 * (address & 3);
    return width == 4 ? word : word & ((1u << (8 * width)) - 1);
}

uint32_t Bus::load_device(uint32_t address, unsigned width) const
{
    if (profile.dma.contains(address))
    {
        const uint32_t registers[] = {source, dest, count, status};
        return slice(registers[((address - profile.dma.base) / 4) & 3], address,
                     width);
    }
    if (profile.uart.contains(address) && address - profile.uart.base == 4)
        return queued_uart < 0;
    if (profile.spi.contains(address))
    {
        if (address - profile.spi.base == 4)
            return spi_end ? 2 : 1;
        if (address - profile.spi.base == 8)
            return spi_control;
    }
    return 0;
}

void Bus::advance(uint64_t time)
{
    now = time;
    if (spi_end && spi_end <= now)
    {
        if (lcd && (spi_control & 1))
        {
            if (const char *error =
                    lcd->transfer_byte(spi_control & 2, spi_byte))
                throw std::runtime_error(error);
        }
        spi_end = 0;
    }
    while (uart_end && uart_end <= now)
    {
        if (uart_output)
            uart_output(uart_byte);
        if (queued_uart < 0)
            uart_end = 0;
        else
        {
            uart_end += uint64_t{10} * profile.clocks_per_bit;
            uart_byte = static_cast<uint8_t>(queued_uart);
            queued_uart = -1;
        }
    }
}

void Bus::send_uart(uint8_t byte)
{
    if (uart_end)
        queued_uart = byte;
    else
    {
        uart_byte = byte;
        uart_end = now + uint64_t{10} * profile.clocks_per_bit;
    }
}

void Bus::send_spi(uint8_t byte)
{
    spi_byte = byte;
    spi_end = now + uint64_t{16} * profile.half_period;
}

void Bus::tick_devices()
{
    advance(now + 1);
    if (status != Busy)
        return;
    const bool spi = dest == profile.spi.base && profile.spi.size;
    if (spi ? spi_end != 0 : queued_uart >= 0)
        return;
    transmit_dma_byte(spi);
}

uint64_t Bus::skip_dma_poll(uint32_t address, uint64_t budget)
{
    // A stable, side-effect-free BUSY read followed by a taken back edge costs
    // two ticks. Stop before the last byte, so the CPU observes DONE normally.
    if (!profile.dma.size || address != profile.dma.base + 12 ||
        !streaming_spi() || uart_end || count <= 1)
        return 0;
    const uint64_t first = spi_end ? spi_end - now : 1;
    const uint64_t period = uint64_t{16} * profile.half_period;
    const uint64_t ticks =
        std::min(budget, first + (count - 2) * period) & ~uint64_t{1};
    const uint64_t end = now + ticks;
    for (uint64_t event = now + first; event <= end; event += period)
    {
        advance(event);
        transmit_dma_byte(true);
    }
    advance(end);
    return ticks;
}

void Bus::transmit_dma_byte(bool spi)
{
    if (!dma_buffered)
    {
        dma_word = load(source & ~3u, 4);
        dma_buffered = true;
    }
    const uint8_t byte = dma_word >> (8 * ((source ^ uint32_t{swap}) & 3));
    if (spi)
        send_spi(byte);
    else
        send_uart(byte);
    ++source;
    if (!(source & 3))
        dma_buffered = false;
    if (--count == 0)
        status = Done;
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

void Bus::store_device(uint32_t address, unsigned width, uint32_t value)
{
    if (profile.uart.contains(address) && address == profile.uart.base)
    {
        if (queued_uart >= 0)
            advance(uart_end);
        send_uart(static_cast<uint8_t>(value));
    }
    else if (profile.spi.contains(address))
    {
        const uint32_t offset = address - profile.spi.base;
        if (offset != 0 && offset != 8)
            return;
        if (spi_end)
            advance(spi_end);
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
    else if (profile.dma.contains(address) && status != Busy)
    {
        switch (address - profile.dma.base)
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
            break;
        }
    }
}
} // namespace rd
