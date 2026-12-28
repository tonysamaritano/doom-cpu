// Scale the frozen 320x200 index buffer to a centered 426x320 picture.
// Ethernet owns either shared read port whenever grant is low.
module tft_scanout
    #(parameter integer CLOCK_HZ = 0)
    (input wire clk, reset, launch, grant,
     output wire busy, read,
     output wire [13 : 0] word_address,
     input wire [31 : 0] word,
     output reg [7 : 0] index,
     input wire [15 : 0] pixel,
     output wire [7 : 0] data,
     output wire wr_n, cs_n, dc, reset_n, initialized);
    if (CLOCK_HZ <= 0)
    begin : invalid_clock
        clock_hz_must_be_positive invalid();
    end

    reg [8 : 0] column, line, x;
    reg [9 : 0] row; // Units of 16 words.
    reg [7 : 0] phase_x;
    reg [2 : 0] phase_y;
    wire end_line = column == (initialized ? 452 : 479);
    wire last = end_line && line == 319;
    wire ready, valid;
    wire take = ready && valid;

    // Nearest neighbor at floor(x * 160/213), floor(y * 5/8). Advance
    // only on acceptance of the high byte. A stalled lookup holds position.
    always @(posedge clk)
    begin
        if (launch)
        begin
            column <= initialized ? 27 : 0;
            line <= 0;
            x <= 0;
            row <= 0;
            phase_x <= 0;
            phase_y <= 0;
        end
        else if (take)
        begin
            if (end_line)
            begin
                column <= initialized ? 27 : 0;
                line <= line + 1'b1;
                x <= 0;
                phase_x <= 0;
                phase_y <= phase_y + 3'd5;
                if (phase_y >= 3)
                    row <= row + 5;
            end
            else
            begin
                column <= column + 1'b1;
                phase_x <= phase_x >= 53 ? phase_x - 53 : phase_x + 160;
                if (phase_x >= 53)
                    x <= x + 1'b1;
            end
        end
    end

    // A granted read returns one cycle later even when the network
    // owns that cycle. Save each result before waiting for the next port.
    reg request, select_byte, lookup, capture, buffered;
    reg [15 : 0] color;
    assign read = request && grant && !reset;
    assign word_address = {row, 4'b0} + {7'b0, x[8 : 2]};
    always @(posedge clk)
    begin
        if (reset)
        begin
            request <= 0;
            select_byte <= 0;
            lookup <= 0;
            capture <= 0;
            buffered <= 0;
        end
        else
        begin
            if (read)
                request <= 0;
            if (launch || (take && !last))
                request <= initialized;
            select_byte <= read;
            if (select_byte)
                index <= word[8 * x[1 : 0] +: 8];
            lookup <= select_byte || (lookup && !grant);
            capture <= lookup && grant;
            if (capture)
                color <= pixel;
            buffered <= capture || (buffered && !take);
        end
    end

    // Startup needs no initialized SRAM. Keep the 27-pixel gutters
    // black and put a white-centered black marker in the top left.
    wire marker = column < 43 && line < 16;
    wire center = column >= 31 && column < 39 && line >= 4 && line < 12;
    wire [15 : 0] bars = column < 80    ? 16'hffff
                         : column < 134 ? 16'hffe0
                         : column < 187 ? 16'h07ff
                         : column < 240 ? 16'h07e0
                         : column < 293 ? 16'hf81f
                         : column < 346 ? 16'hf800
                         : column < 400 ? 16'h001f
                                        : 16'h0000;
    wire [15 : 0] pattern = column < 27 ? 0 : marker ? {16{center}} : bars;
    assign valid = !initialized || buffered;
    tft_8080 #(.CLOCK_HZ(CLOCK_HZ))
        panel(.clk(clk),
              .reset(reset),
              .start(launch),
              .busy(busy),
              .initialized(initialized),
              .valid(valid),
              .last(last),
              .pixel(initialized ? color : pattern),
              .ready(ready),
              .data(data),
              .wr_n(wr_n),
              .cs_n(cs_n),
              .dc(dc),
              .reset_n(reset_n));
endmodule
