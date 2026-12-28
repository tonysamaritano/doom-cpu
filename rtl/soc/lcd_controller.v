// The graphics FIFO orders PRESENT behind framebuffer writes and the
// firmware's TP1 fence. Its read reply transfers ownership of the complete
// snapshot to the CPU clock domain. The next PRESENT waits for SPI idle.
module lcd_controller
    #(parameter integer CLOCK_HZ = 0)
    (input wire clk, reset, gfx_clk, gfx_reset,
     input wire configure, palette_write, present, launch,
     input wire [23 : 0] data,
     output wire idle, palette_ready,
     output reg [31 : 0] frames,
     input wire capture,
     output wire copying,
     output wire [13 : 0] source,
     input wire [31 : 0] source_data,
     input wire source_valid,
     output wire captured,
     output wire lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl);
    if (CLOCK_HZ <= 0)
    begin : invalid_clock
        clock_hz_must_be_positive invalid();
    end

    reg [3 : 0] settings, selected;
    always @(posedge clk)
    begin
        if (reset)
            settings <= 0;
        else if (configure)
            settings <= data[3 : 0];
        if (present)
            selected <= settings;
    end

    wire busy, read;
    wire [13 : 0] word_address;
    wire [31 : 0] word;
    wire [7 : 0] index;
    wire [15 : 0] pixel;
    frame_capture frame(.clk(clk),
                        .reset(reset),
                        .gfx_clk(gfx_clk),
                        .gfx_reset(gfx_reset),
                        .palette_write(palette_write),
                        .present(present),
                        .data(data),
                        .palette_ready(palette_ready),
                        .capture(capture),
                        .copying(copying),
                        .source(source),
                        .source_data(source_data),
                        .source_valid(source_valid),
                        .captured(captured),
                        .read(read),
                        .word_address(word_address),
                        .word(word),
                        .index(index),
                        .pixel(pixel));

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
    lcd_scanout #(.CLOCK_HZ(CLOCK_HZ))
        panel(.clk(clk),
              .reset(reset),
              .launch(launch),
              .blank(1'b0),
              .grant(1'b1),
              .mode(selected[1 : 0]),
              .speed(selected[3 : 2]),
              .busy(busy),
              .read(read),
              .word_address(word_address),
              .word(word),
              .index(index),
              .pixel(pixel),
              .lcd_clk(lcd_clk),
              .lcd_din(lcd_din),
              .lcd_cs_n(lcd_cs_n),
              .lcd_dc(lcd_dc),
              .lcd_reset_n(lcd_reset_n),
              .lcd_bl(lcd_bl));
endmodule
