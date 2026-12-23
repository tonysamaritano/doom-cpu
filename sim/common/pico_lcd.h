#pragma once

#include <array>
#include <cstdint>

// Write-only ST7789VW subset used by the Pico-LCD-1.3. Decode only the
// external pins. Publish a frame on CS release, after the final falling
// edge. RAM contents persist between windows, including the border.
class PicoLcd
{
  public:
    explicit PicoLcd(unsigned clock_hz = 65'000'000)
        : sleep_delay(uint64_t(clock_hz) * 120 / 1000)
    {
    }

    unsigned frame_count() const
    {
        return frames;
    }

    unsigned clear_count() const
    {
        return clears;
    }

    unsigned half_period() const
    {
        return completed_period;
    }

    uint16_t pixel(unsigned x, unsigned y) const
    {
        return displayed[240 * y + x];
    }

    // Sample after each CPU edge, including reset. Stop on the first error.
    const char *sample(bool cs_n, bool clk, bool dc, bool din, bool reset_n,
                       bool bl)
    {
        ++cycle;
        if (!reset_n)
        {
            if (!cs_n || clk || bl)
                return "LCD pins active during reset";
            selected = previous_clock = column = row = false;
            rgb565 = oriented = inverted = enabled = false;
            frames = clears = completed_period = 0;
            bits = divider = command = bytes = 0;
            wake = 0;
            last_reset = cycle;
            return nullptr;
        }
        if (cs_n && clk)
            return "SCLK high with LCD deselected";
        if (clk && (din != previous_din || dc != previous_dc))
            return "LCD data changed at a rising edge or while SCLK high";
        if (bl && !frames && !cs_n)
            return "LCD backlight on before first frame";

        if (!cs_n && !selected)
        {
            if (clk)
                return "LCD selected with SCLK high";
            if (cycle - last_reset < sleep_delay)
                return "LCD selected before reset recovery";
            selected = true;
            divider = command = bytes = 0;
            fall = cycle;
        }
        if (cs_n && selected)
        {
            if (bits || previous_clock || command != 0x2c || bytes != length ||
                clearing)
                return "incomplete LCD frame on CS release";
            selected = false;
            completed_period = divider;
            displayed = ram;
            ++frames;
        }
        if (clk && !previous_clock)
        {
            // Only RAMWR payload bytes run at the selected pixel rate.
            // Classify before decoding, since the last command bit can
            // change the interpretation of the following data.
            if (!bits)
                pixel_byte = dc && command == 0x2c;
            else if (dc != data || cycle - fall != (pixel_byte ? divider : 4))
                return "incorrect LCD low period or D/C changed inside byte";
            data = dc;
            rise = cycle;
            shift = (shift << 1) | din;
            if (++bits == 8)
            {
                bits = 0;
                if (const char *error = transfer())
                    return error;
            }
        }
        if (!clk && previous_clock)
        {
            const auto period = cycle - rise;
            if (pixel_byte)
            {
                if ((period != 1 && period != 2 && period != 4) ||
                    (divider && period != divider))
                    return "inconsistent LCD pixel rate";
                divider = period;
            }
            else if (period != 4)
                return "incorrect LCD command or parameter clock period";
            if (rise - fall < period || rise - dc_change < period)
                return "LCD low period or D/C setup too short";
            fall = cycle;
        }
        if (dc != previous_dc)
            dc_change = cycle;
        previous_clock = clk;
        previous_din = din;
        previous_dc = dc;
        return nullptr;
    }

  private:
    const char *transfer()
    {
        if (!data)
        {
            if (command == 0x2c)
            {
                if (!clearing || bytes != length)
                    return "unexpected command inside LCD raster";
                ++clears;
            }
            if ((command == 0x2a || command == 0x2b) && bytes != 4)
                return "truncated LCD address";
            command = shift;
            bytes = 0;
            switch (command)
            {
            case 0x11: // SLPOUT
                wake = cycle;
                break;
            case 0x21: // INVON
                inverted = true;
                break;
            case 0x29: // DISPON
                if (!wake || cycle - wake < sleep_delay)
                    return "LCD enabled before sleep-out delay";
                if (!oriented || !rgb565 || !inverted)
                    return "invalid LCD format or orientation";
                enabled = true;
                break;
            case 0x2c: // RAMWR
                if (!enabled || !column || !row)
                    return "LCD write before initialization or window setup";
                column = row = false;
                x = left;
                y = top;
                length = (right - left + 1) * (bottom - top + 1) * 2;
                clearing = length == 240 * 240 * 2;
                break;
            }
            return nullptr;
        }
        ++bytes;
        switch (command)
        {
        case 0x36: // MADCTL
            oriented = bytes == 1 && shift == 0x70;
            break;
        case 0x3a: // COLMOD
            rgb565 = bytes == 1 && shift == 0x05;
            break;
        case 0x2a: // CASET
        case 0x2b: // RASET
            address = (address << 8) | shift;
            if (bytes > 4)
                return "extra LCD address byte";
            if (bytes == 4)
            {
                unsigned start = address >> 16, end = address & 0xffff;
                if (start > end || end >= 240)
                    return "invalid LCD window bounds";
                if (command == 0x2a)
                {
                    left = start;
                    right = end;
                    column = true;
                }
                else
                {
                    top = start;
                    bottom = end;
                    row = true;
                }
            }
            break;
        case 0x2c:
            if (bytes > length || (clearing && shift))
                return "LCD window overrun or nonblack clear";
            if (bytes & 1)
                high = shift;
            else
            {
                ram[y * 240 + x] = (high << 8) | shift;
                if (++x > right)
                {
                    x = left;
                    ++y;
                }
            }
            break;
        }
        return nullptr;
    }

    std::array<uint16_t, 240 * 240> ram{}, displayed{};
    const uint64_t sleep_delay;
    uint64_t cycle = 0, rise = 0, fall = 0, dc_change = 0;
    uint64_t wake = 0, last_reset = 0;
    bool previous_clock = false, previous_dc = false, previous_din = false;
    bool selected = false, data = false, clearing = false, pixel_byte = false;
    bool enabled = false, oriented = false, inverted = false, rgb565 = false;
    bool column = false, row = false;
    uint8_t shift = 0, high = 0, command = 0;
    uint32_t address = 0;
    unsigned bits = 0, bytes = 0, divider = 0, completed_period = 0;
    unsigned length = 0, x = 0, y = 0;
    unsigned left = 0, right = 0, top = 0, bottom = 0, frames = 0, clears = 0;
};
