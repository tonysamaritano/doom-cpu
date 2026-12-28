#include "../peripheral_test.h"
#include "Vcached_graphics.h"
#include "pico_lcd.h"

namespace
{
constexpr unsigned frame = 0x10040000, config = 0x400000a0;
constexpr unsigned palette = config + 4, present = config + 8;
constexpr unsigned count = config + 12;
constexpr unsigned debounce = TEST_CLOCK_HZ / 100;
constexpr unsigned idle = 1, replay = 2;

struct Pattern
{
    unsigned mode, speed, seed;

    // Exercise every byte lane with a nonuniform, asymmetric source.
    unsigned index(unsigned offset) const
    {
        return (offset * 13 + (offset / 320) * 37 + seed * 47) & 255;
    }

    unsigned color(unsigned i) const
    {
        return (i * 0x211d + seed * 0x4427) & 65535;
    }

    // Independent reference using integer division instead of stepping
    // accumulators. Only the 1:1 mode crops the source.
    unsigned pixel(unsigned x, unsigned y) const
    {
        constexpr unsigned heights[]{180, 150, 120, 200};
        unsigned width = mode == 2 ? 160 : 240;
        unsigned height = heights[mode];
        x -= (240 - width) / 2;
        y -= (240 - height) / 2;
        if (x >= width || y >= height)
            return 0;
        unsigned sx = mode == 3 ? x + 40 : x * 320 / width;
        return color(index((y * 200 / height) * 320 + sx));
    }
};

class Display
{
    VerilatedContext context;
    Vcached_graphics dut{&context};
    PicoLcd panel{TEST_CLOCK_HZ};
    unsigned cycles = 0, next_gfx = 1;

    // CPU and graphics periods are 5 and 13 time units. Evaluate
    // coincident rising edges together, including after a skewed reset.
    void tick()
    {
        check(++cycles < 40'000'000, "LCD simulation timeout");
        if (next_gfx < cycles * 5)
        {
            dut.gfx_clk = 1;
            dut.eval();
            dut.gfx_clk = 0;
            dut.eval();
            next_gfx += 13;
        }
        dut.clk = 1;
        dut.gfx_clk = next_gfx == cycles * 5;
        if (dut.gfx_clk)
            next_gfx += 13;
        dut.eval();
        if (const char *error =
                panel.sample(dut.lcd_cs_n, dut.lcd_clk, dut.lcd_dc, dut.lcd_din,
                             dut.lcd_reset_n, dut.lcd_bl))
            check(false, error);
        dut.clk = dut.gfx_clk = 0;
        dut.eval();
    }

    void wait(unsigned clocks)
    {
        for (unsigned i = 0; i < clocks; ++i)
            tick();
    }

    void request(unsigned addr, bool write, unsigned data, unsigned mask)
    {
        dut.req_addr = addr;
        dut.req_write = write;
        dut.req_mask = mask;
        dut.req_data = data;
        dut.req_control = 0;
        dut.req_lcd = addr >= config;
        dut.req_valid = 1;
        dut.eval();
        while (!dut.req_ready)
            tick();
        tick();
        dut.req_valid = 0;
        dut.eval();
    }

    unsigned response(bool fault)
    {
        while (!dut.rsp_valid)
            tick();
        check(dut.rsp_fault == fault, "incorrect LCD fault classification");
        const unsigned result = dut.rsp_data;
        tick();
        check(!dut.rsp_valid, "duplicate LCD response");
        return result;
    }

    unsigned transfer(unsigned addr, bool write = false, unsigned data = 0,
                      unsigned mask = 15, bool fault = false)
    {
        request(addr, write, data, mask);
        return response(fault);
    }

    void reset()
    {
        dut.req_valid = 0;
        dut.reset = 1;
        wait(5);
        dut.gfx_reset = 1;
        wait(16);
        check(!dut.lcd_reset_n && !dut.lcd_bl && !dut.lcd_clk && dut.lcd_cs_n,
              "LCD pins active on reset");
        dut.gfx_reset = 0;
        wait(5);
        dut.reset = 0;
        wait(12);
        check(!dut.rsp_valid && transfer(config) == 1 && transfer(count) == 0,
              "stale LCD response or work after reset");
    }

    void faults()
    {
        for (unsigned mask = 0; mask < 15; ++mask)
        {
            transfer(config, false, 0, mask, true);
            transfer(config, true, 1, mask, true);
            transfer(palette, true, 0xabcdef, mask, true);
            transfer(present, false, 0, mask, true);
            transfer(count, false, 0, mask, true);
        }
        transfer(palette, false, 0, 15, true);
        transfer(present, true, 0, 15, true);
        transfer(count, true, 0, 15, true);
        transfer(config, true, 12, 15, true);
        transfer(config, true, 16, 15, true);
        transfer(palette, true, 1u << 24, 15, true);
        check(transfer(config) == 1 && !dut.lcd_bl,
              "invalid access started a transfer");
    }

    void button(bool level, unsigned clocks)
    {
        dut.btn0 = level;
        wait(clocks);
    }

    void replay_button()
    {
        // Neither short press can contribute to the next qualification.
        button(true, debounce - 1);
        button(false, 1);
        button(true, debounce - 1);
        button(false, 3);
        check(transfer(config) == idle, "BTN0 bounce requested replay");

        // The CONFIG write is accepted on the qualifying edge, after two
        // synchronizer clocks. A new press wins over acknowledgement.
        button(true, debounce + 1);
        transfer(config, true, 8);
        check(transfer(config) == (idle | replay), "lost concurrent BTN0");
        transfer(config, true, 12, 15, true);
        transfer(config, true, 8, 1, true);
        transfer(palette, true, 0);
        check(transfer(config) == (idle | replay), "BTN0 cleared without ACK");
        transfer(config, true, 8);
        wait(debounce + 2);
        check(transfer(config) == idle, "held BTN0 retriggered after ACK");

        button(false, debounce - 1);
        button(true, debounce + 2);
        check(transfer(config) == idle, "short release rearmed BTN0");
        button(false, debounce);
        button(true, debounce);
        button(false, debounce + 2);
        check(transfer(config) == (idle | replay), "lost fresh BTN0 press");
        reset();
        wait(debounce + 2);
        check(transfer(config) == idle, "stale BTN0 after reset");
    }

    void stage(Pattern pattern)
    {
        transfer(config, true, pattern.mode | (pattern.speed << 2));
        for (unsigned i = 0; i < 256; ++i)
            transfer(palette, true, (i << 16) | pattern.color(i));
        for (unsigned i = 0; i < 320 * 200; i += 4)
        {
            unsigned word = 0;
            for (unsigned j = 0; j < 4; ++j)
                word |= pattern.index(i + j) << (8 * j);
            transfer(frame + i, true, word);
        }
    }

    void cancel()
    {
        request(present, false, 0, 15);
        for (unsigned i = 0; i < 8'000; ++i)
        {
            check(!dut.rsp_valid, "PRESENT returned during copy");
            tick();
        }
        reset();

        // The scaled test clock fits a full press and release into a
        // blocking PRESENT. The CPU must still see it during scanout.
        request(present, false, 0, 15);
        button(true, debounce);
        button(false, debounce + 2);
        check(!dut.rsp_valid, "copy completed before BTN0 release");
        check(response(false) == 0, "unexpected PRESENT reply");
        check(transfer(config) == replay, "lost BTN0 during copy");
        while (!dut.lcd_clk)
            tick();
        wait(10);
        check(!panel.frame_count(), "completed a partial LCD frame");
        reset();
    }

    void verify(Pattern expected, unsigned clears, unsigned frames)
    {
        check(panel.frame_count() == frames && transfer(count) == frames,
              "wrong number of completed LCD frames");
        check(panel.half_period() == (4u >> expected.speed),
              "wrong SPI divider");
        check(panel.clear_count() == clears && dut.lcd_bl,
              "missing backlight or incorrect LCD clear count");
        for (unsigned y = 0; y < 240; ++y)
            for (unsigned x = 0; x < 240; ++x)
                if (panel.pixel(x, y) != expected.pixel(x, y))
                {
                    std::cerr << "Frame " << frames << " at " << x << ',' << y
                              << " expected " << expected.pixel(x, y)
                              << ", got " << panel.pixel(x, y) << '\n';
                    check(false, "LCD pixel mismatch");
                }
    }

    void wait_idle()
    {
        while (!transfer(config))
        {
            const auto completed = transfer(count);
            check(completed <= panel.frame_count(),
                  "frame counter advanced before CS release");
        }
    }

    void restart_line(unsigned pixels)
    {
        stage({0, 2, 7});
        check(transfer(present) == 0, "unexpected PRESENT reply");
        // Skip the black clear. Count RGB565 bits at the SPI pins and
        // reset on the last sampling edge, before the next pixel starts.
        while (panel.event() != PicoLcd::Event::Pixels)
            tick();
        for (unsigned bits = 0; bits < pixels * 16;)
        {
            const bool low = !dut.lcd_clk;
            tick();
            if (low && dut.lcd_clk)
                ++bits;
        }
        check(!panel.frame_count(), "completed a partial LCD line");
        reset();

        constexpr Pattern next{0, 2, 8};
        stage(next);
        check(transfer(present) == 0, "unexpected PRESENT reply");
        wait_idle();
        verify(next, 1, 1);
        reset();
    }

  public:
    void run()
    {
        dut.btn0 = 0;
        reset();
        faults();
        replay_button();
        cancel();
        // Interrupt both nonzero remainders of the 4:3 horizontal step.
        restart_line(7);
        restart_line(8);
        // Mutate the live framebuffer, palette, size and divider as soon as
        // PRESENT returns. The next PRESENT waits for the previous transfer.
        constexpr Pattern images[] = {{0, 2, 1}, {0, 2, 2}, {1, 2, 3},
                                      {2, 1, 4}, {2, 0, 5}, {3, 2, 6}};
        unsigned clears = 0, n = 0;
        for (auto image : images)
        {
            const unsigned start = cycles;
            stage(image);
            if (n)
                check(transfer(config) == 0 && transfer(count) == n - 1,
                      "CPU unable to stage while LCD is transmitting");
            check(transfer(present) == 0, "unexpected PRESENT reply");
            // Between the second and third handoffs we send one 240x180
            // frame at 32.5 MHz and copy the following frame. Only the
            // initialization delays are accelerated in this model.
            if (n == 2)
                check(cycles - start < 65'000'000 / 35,
                      "steady-state LCD transfer missed 35 FPS budget");
            if (n)
                verify(images[n - 1], clears, n);
            if (!n || image.mode != images[n - 1].mode)
                ++clears;
            ++n;
            check(transfer(config) == 0, "LCD idle immediately after PRESENT");
        }
        wait_idle();
        verify(images[n - 1], clears, n);
        dut.final();
    }
};
} // namespace

int main()
{
    Display().run();
}
