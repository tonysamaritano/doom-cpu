#include "spi_lcd.h"
#include "../rtl/peripheral_test.h"
#include <string_view>

namespace
{
constexpr unsigned pixel_count = 320 * 200;

void accepted(const char *error)
{
    if (error)
        check(false, error);
}

void rejected(const char *error, std::string_view reason)
{
    check(error &&
              std::string_view{error}.find(reason) != std::string_view::npos,
          reason);
}

void select(SpiLcd &lcd)
{
    accepted(lcd.sample(true, false, false, false));
    accepted(lcd.sample(false, false, false, false));
}

const char *send(SpiLcd &lcd, uint8_t byte, bool data_mode)
{
    for (int bit = 7; bit >= 0; --bit)
    {
        if (const char *error =
                lcd.sample(false, true, data_mode, (byte >> bit) & 1))
            return error;
        if (const char *error = lcd.sample(false, false, data_mode, false))
            return error;
    }
    return nullptr;
}

void pixel(SpiLcd &lcd, uint16_t rgb565)
{
    accepted(send(lcd, rgb565 >> 8, true));
    accepted(send(lcd, rgb565 & 0xff, true));
}

void frame(SpiLcd &lcd, uint16_t first, uint16_t last)
{
    select(lcd);
    accepted(send(lcd, 0x2c, false));
    pixel(lcd, first);
    for (unsigned i = 1; i < pixel_count - 1; ++i)
        pixel(lcd, 0x8410);
    pixel(lcd, last);
}

void frame_publication()
{
    SpiLcd lcd;
    check(!lcd.frame() && !lcd.receiving_frame(), "LCD must start idle");
    frame(lcd, 0xf800, 0x001f);
    check(!lcd.frame() && lcd.receiving_frame(),
          "LCD exposed a frame before chip select released");
    accepted(lcd.sample(true, false, true, false));
    const auto *pixels = lcd.frame();
    check(!lcd.receiving_frame() && pixels && pixels->size() == pixel_count * 3,
          "LCD failed to publish a complete RGB888 raster");
    check((*pixels)[0] == 255 && (*pixels)[1] == 0 && (*pixels)[2] == 0 &&
              (*pixels)[3] == 132 && (*pixels)[4] == 130 &&
              (*pixels)[5] == 132 && (*pixels)[pixels->size() - 3] == 0 &&
              (*pixels)[pixels->size() - 2] == 0 && pixels->back() == 255,
          "incorrect RGB565 values at the beginning or end of the raster");

    frame(lcd, 0x07e0, 0xffff);
    check(lcd.receiving_frame() && (*lcd.frame())[0] == 255 &&
              (*lcd.frame())[1] == 0 && lcd.frame()->back() == 255,
          "the next transfer overwrote the displayed frame");
    accepted(lcd.sample(true, false, true, false));
    pixels = lcd.frame();
    check(!lcd.receiving_frame() && (*pixels)[0] == 0 && (*pixels)[1] == 255 &&
              (*pixels)[2] == 0 && (*pixels)[pixels->size() - 3] == 255 &&
              (*pixels)[pixels->size() - 2] == 255 && pixels->back() == 255,
          "LCD failed to replace the displayed frame");
}

void control_phases()
{
    SpiLcd idle_clock, select_clock, command, command_mode, data_mode;
    rejected(idle_clock.sample(true, true, false, false), "inactive");
    rejected(select_clock.sample(false, true, false, false), "chip selection");
    select(command);
    rejected(send(command, 0x2d, false), "0x2c");
    select(command_mode);
    accepted(command_mode.sample(false, true, false, false));
    accepted(command_mode.sample(false, false, true, false));
    rejected(command_mode.sample(false, true, true, false), "data/command");
    select(data_mode);
    accepted(send(data_mode, 0x2c, false));
    rejected(send(data_mode, 0xff, false), "data/command");
}

void transfer_length()
{
    SpiLcd empty, half_pixel, partial_byte, extra;
    select(empty);
    rejected(empty.sample(true, false, false, false), "before the full frame");
    select(half_pixel);
    accepted(send(half_pixel, 0x2c, false));
    accepted(send(half_pixel, 0xff, true));
    rejected(half_pixel.sample(true, false, true, false),
             "before the full frame");
    select(partial_byte);
    accepted(partial_byte.sample(false, true, false, false));
    accepted(partial_byte.sample(false, false, false, false));
    rejected(partial_byte.sample(true, false, false, false),
             "before the full frame");
    frame(extra, 0x0000, 0x0000);
    rejected(send(extra, 0, true), "extra clock");
    check(!empty.frame() && !half_pixel.frame() && !partial_byte.frame() &&
              !extra.frame(),
          "LCD displayed a malformed frame");
}

void byte_transfers()
{
    SpiLcd pins, bytes;
    rejected(bytes.transfer_byte(false, 0x2c), "selected");
    select(pins);
    select(bytes);
    rejected(bytes.transfer_byte(true, 0x2c), "data/command");
    accepted(bytes.transfer_byte(false, 0x2c));
    accepted(send(pins, 0x2c, false));
    for (unsigned i = 0; i < pixel_count * 2; ++i)
    {
        const auto byte = static_cast<uint8_t>(i * 37);
        accepted(bytes.transfer_byte(true, byte));
        accepted(send(pins, byte, true));
    }
    rejected(bytes.transfer_byte(true, 0), "extra clock");
    accepted(bytes.sample(true, false, true, false));
    accepted(pins.sample(true, false, true, false));
    check(bytes.frame_count() == 1 && *bytes.frame() == *pins.frame(),
          "SPI byte and pin captures differ");
    select(bytes);
    accepted(bytes.sample(false, true, false, false));
    rejected(bytes.transfer_byte(false, 0x2c), "aligned");
}
} // namespace

int main()
{
    byte_transfers();
    frame_publication();
    control_phases();
    transfer_length();
}
