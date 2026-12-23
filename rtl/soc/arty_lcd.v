// The graphics FIFO orders PRESENT behind framebuffer writes and the
// firmware's TP1 fence. Its read reply transfers ownership of the complete
// snapshot to the CPU clock domain. The next PRESENT waits for SPI idle.
module arty_lcd
    #(parameter integer CLOCK_HZ = 65000000)
    (input wire clk, reset, gfx_clk, gfx_reset,
     input wire configure, palette_write, present, launch,
     input wire [23 : 0] data,
     output wire idle, palette_ready,
     output reg [31 : 0] frames,
     input wire capture,
     output reg copying,
     output reg [13 : 0] source,
     input wire [31 : 0] source_data,
     input wire source_valid,
     output wire captured,
     output wire lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl);

    // The FIFO head owns the highest-priority graphics SRAM port until
    // the last read response. Tag reads so the preceding write's response
    // cannot be mistaken for word zero. Shared reset invalidates both sides.
    localparam [13 : 0] LAST_WORD = 15999;
    reg [13 : 0] destination;
    reg reading;
    wire put = reading && source_valid && !gfx_reset;
    assign captured = put && destination == LAST_WORD;
    always @(posedge gfx_clk)
    begin
        if (gfx_reset)
        begin
            copying <= 0;
            reading <= 0;
            source <= 0;
        end
        else
        begin
            reading <= copying;
            if (capture)
            begin
                copying <= 1;
                source <= 0;
            end
            if (copying)
            begin
                destination <= source;
                source <= source + 1'b1;
                if (source == LAST_WORD)
                    copying <= 0;
            end
        end
    end

    // The display gets an immutable palette alongside its image. Firmware
    // can replace any staging entry during a transfer. Copy all 256 entries
    // while the graphics side captures the frame, before returning PRESENT.
    reg [3 : 0] settings, selected;
    reg [7 : 0] entry;
    reg loading;
    assign palette_ready = !loading;
    always @(posedge clk)
    begin
        if (reset)
        begin
            loading <= 0;
            settings <= 0;
        end
        else
        begin
            if (configure)
                settings <= data[3 : 0];
            if (present)
            begin
                selected <= settings;
                loading <= 1;
                entry <= 0;
            end
            else if (loading)
            begin
                entry <= entry + 1'b1;
                if (&entry)
                    loading <= 0;
            end
        end
    end

    wire [1 : 0] mode = selected[1 : 0];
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
    wire [13 : 0] word_address = row + {7'b0, x[8 : 2]};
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

    // One dual-clock RAM, with no combinational path between domains.
    // Suppress reads while graphics owns the buffer. A held address lets
    // the pipeline absorb any length of SPI command or byte stall.
    wire busy;
    wire [31 : 0] word;
    reg [1 : 0] lane;
    reg [7 : 0] index;
    wire [15 : 0] pixel;
    reg [2 : 0] filled;
    arty_snapshot snapshot(.write_clk(gfx_clk),
                           .write(put),
                           .write_address(destination),
                           .write_data(source_data),
                           .read_clk(clk),
                           .read(busy),
                           .read_address(word_address),
                           .read_data(word));
    arty_palette palette(.clk(clk),
                         .write(palette_write),
                         .write_address(data[23 : 16]),
                         .write_data(data[15 : 0]),
                         .copy(loading),
                         .entry(entry),
                         .index(index),
                         .pixel(pixel));
    assign valid = filled[2];
    always @(posedge clk)
    begin
        if (busy)
            lane <= x[1 : 0];
        index <= word[8 * lane +: 8];
        if (reset || !busy || (take && valid))
            filled <= 0;
        else
            filled <= {filled[1 : 0], 1'b1};
    end

    reg transferring;
    assign idle = !busy && !transferring;
    always @(posedge clk)
    begin
        if (reset)
        begin
            transferring <= 0;
            frames <= 0;
        end
        else
        begin
            transferring <= busy;
            if (transferring && !busy)
                frames <= frames + 1'b1;
        end
    end
    pico_lcd #(.CLOCK_HZ(CLOCK_HZ))
        panel(.clk(clk),
              .reset(reset),
              .start(launch),
              .mode(mode),
              .speed(selected[3 : 2]),
              .busy(busy),
              .pixel_valid(valid),
              .pixel(pixel),
              .pixel_ready(take),
              .lcd_clk(lcd_clk),
              .lcd_din(lcd_din),
              .lcd_cs_n(lcd_cs_n),
              .lcd_dc(lcd_dc),
              .lcd_reset_n(lcd_reset_n),
              .lcd_bl(lcd_bl));
endmodule
