// One synchronous index read, a byte selection and one palette lookup.
// The address advances only when the SPI transmitter accepts a pixel.
module lcd_scanout
    #(parameter integer CLOCK_HZ = 0)
    (input wire clk, reset, launch, blank, grant,
     input wire [1 : 0] mode, speed,
     output wire busy, read,
     output wire [13 : 0] word_address,
     input wire [31 : 0] word,
     output reg [7 : 0] index,
     input wire [15 : 0] pixel,
     output wire lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl);
    if (CLOCK_HZ <= 0)
    begin : invalid_clock
        clock_hz_must_be_positive invalid();
    end

    wire small_window = mode == 2;
    wire crop = mode == 3;
    // Nearest neighbor, starting at the top-left sample. For a 240-wide
    // output use 4/3 input pixels per step. Vertical ratios are 10/9,
    // 4/3 and 5/3. The unscaled 240x200 window starts at source x=40.
    reg [7 : 0] column;
    reg [8 : 0] x;
    reg [1 : 0] phase_x;
    reg [3 : 0] phase_y;
    reg [13 : 0] row;
    wire [3 : 0] denominator = mode == 0 ? 9 : 3;
    wire [3 : 0] next_phase = phase_y + (small_window ? 2 : 1);
    wire skip_line = !crop && next_phase >= denominator;
    assign word_address = row + {7'b0, x[8 : 2]};
    wire take, valid;
    wire [8 : 0] first_x = crop ? 40 : 0;
    always @(posedge clk)
    begin
        if (launch)
        begin
            column <= 0;
            row <= 0;
            x <= first_x;
            phase_x <= 0;
            phase_y <= 0;
        end
        else if (valid && take)
        begin
            if (column == (small_window ? 159 : 239))
            begin
                column <= 0;
                x <= first_x;
                phase_x <= 0;
                row <= row + (skip_line ? 160 : 80);
                phase_y <= crop        ? 0
                           : skip_line ? next_phase - denominator
                                       : next_phase;
            end
            else
            begin
                column <= column + 1'b1;
                x <= x + ((small_window || (!crop && phase_x == 2)) ? 2 : 1);
                phase_x <= phase_x == 2 ? 0 : phase_x + 1'b1;
            end
        end
    end

    // A denied cycle can still return the word requested last cycle.
    // Track each stage separately. The palette is also synchronous, so
    // only a granted lookup can qualify the next cycle's pixel.
    reg [1 : 0] lane;
    reg [2 : 0] filled;
    assign read = busy && !blank && grant;
    assign valid = filled[2];
    always @(posedge clk)
    begin
        if (read)
            lane <= x[1 : 0];
        if (filled[0])
            index <= word[8 * lane +: 8];
        if (reset || !busy || blank || (take && valid))
            filled <= 0;
        else
            filled <= {filled[1] && grant, filled[0], grant};
    end

    pico_lcd #(.CLOCK_HZ(CLOCK_HZ))
        panel(.clk(clk),
              .reset(reset),
              .start(launch),
              .mode(mode),
              .speed(speed),
              .busy(busy),
              .pixel_valid(blank || valid),
              .pixel(blank ? 16'b0 : pixel),
              .pixel_ready(take),
              .lcd_clk(lcd_clk),
              .lcd_din(lcd_din),
              .lcd_cs_n(lcd_cs_n),
              .lcd_dc(lcd_dc),
              .lcd_reset_n(lcd_reset_n),
              .lcd_bl(lcd_bl));
endmodule
