// Waveshare Pico-LCD-1.3 with an ST7789VW. Start one transaction while
// idle. The first transaction initializes the display. A window change
// clears all 240 by 240 pixels before streaming the new rectangle.
module pico_lcd
    #(parameter integer CLOCK_HZ = 0)
    (input wire clk, reset, start,
     input wire [1 : 0] mode, speed,
     output wire busy,
     input wire pixel_valid,
     input wire [15 : 0] pixel,
     output wire pixel_ready,
     output wire lcd_clk, lcd_din,
     output reg lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl);
    if (CLOCK_HZ <= 0)
    begin : invalid_clock
        clock_hz_must_be_positive invalid();
    end

    // The ninth bit is D/C. The panel's landscape orientation, power
    // and gamma settings follow Waveshare's Pico-LCD-1.3 reference.
    // https://github.com/waveshare/Pico_code/blob/main/Python/Pico-LCD-1.3/Pico-LCD-1.3.py
    localparam [5 : 0] SLEEP_OUT = 58, DISPLAY_ON = 59;
    function [8 : 0] setup_byte;
        input [5 : 0] index;
        case (index)
            0:
                setup_byte = 9'h036; // Memory access, horizontal RGB.
            1:
                setup_byte = 9'h170;
            2:
                setup_byte = 9'h03a; // RGB565.
            3:
                setup_byte = 9'h105;
            4:
                setup_byte = 9'h0b2; // Porch.
            5, 6:
                setup_byte = 9'h10c;
            7:
                setup_byte = 9'h100;
            8, 9:
                setup_byte = 9'h133;
            10:
                setup_byte = 9'h0b7; // Gate voltage.
            11:
                setup_byte = 9'h135;
            12:
                setup_byte = 9'h0bb; // VCOM.
            13:
                setup_byte = 9'h119;
            14:
                setup_byte = 9'h0c0; // LCM control.
            15:
                setup_byte = 9'h12c;
            16:
                setup_byte = 9'h0c2; // Enable VRH and VDV.
            17:
                setup_byte = 9'h101;
            18:
                setup_byte = 9'h0c3;
            19:
                setup_byte = 9'h112;
            20:
                setup_byte = 9'h0c4;
            21:
                setup_byte = 9'h120;
            22:
                setup_byte = 9'h0c6; // Frame rate.
            23:
                setup_byte = 9'h10f;
            24:
                setup_byte = 9'h0d0; // Power.
            25:
                setup_byte = 9'h1a4;
            26:
                setup_byte = 9'h1a1;
            27:
                setup_byte = 9'h0e0; // Positive gamma.
            28:
                setup_byte = 9'h1d0;
            29:
                setup_byte = 9'h104;
            30:
                setup_byte = 9'h10d;
            31:
                setup_byte = 9'h111;
            32:
                setup_byte = 9'h113;
            33:
                setup_byte = 9'h12b;
            34:
                setup_byte = 9'h13f;
            35:
                setup_byte = 9'h154;
            36:
                setup_byte = 9'h14c;
            37:
                setup_byte = 9'h118;
            38:
                setup_byte = 9'h10d;
            39:
                setup_byte = 9'h10b;
            40:
                setup_byte = 9'h11f;
            41:
                setup_byte = 9'h123;
            42:
                setup_byte = 9'h0e1; // Negative gamma.
            43:
                setup_byte = 9'h1d0;
            44:
                setup_byte = 9'h104;
            45:
                setup_byte = 9'h10c;
            46:
                setup_byte = 9'h111;
            47:
                setup_byte = 9'h113;
            48:
                setup_byte = 9'h12c;
            49:
                setup_byte = 9'h13f;
            50:
                setup_byte = 9'h144;
            51:
                setup_byte = 9'h151;
            52:
                setup_byte = 9'h12f;
            53, 54:
                setup_byte = 9'h11f;
            55:
                setup_byte = 9'h120;
            56:
                setup_byte = 9'h123;
            57:
                setup_byte = 9'h021; // Inversion on.
            SLEEP_OUT:
                setup_byte = 9'h011;
            default:
                setup_byte = 9'h029; // Display on.
        endcase
    endfunction

    localparam integer MS = (CLOCK_HZ + 999) / 1000;
    localparam integer RESET_LAST = 20 * MS - 1, WAIT_LAST = 120 * MS - 1;
    localparam integer WAIT_BITS = $clog2(WAIT_LAST + 1);
    localparam [3 : 0] IDLE = 0, HOLD_RESET = 1, RECOVER = 2, SELECT = 3,
                       SETUP = 4, WAKE = 5, WINDOW = 6, PIXELS = 7, DRAIN = 8,
                       DESELECT = 9, HOLD_CS = 10;
    reg [3 : 0] state;
    reg [WAIT_BITS - 1 : 0] delay;
    reg [1 : 0] frame_mode, pixel_reload;
    reg [5 : 0] index;
    reg clearing, low;
    reg [15 : 0] remaining;
    reg [7 : 0] saved;
    assign busy = state != IDLE;

    // CASET and RASET include both endpoints. All four windows are
    // centered, and their coordinates fit in the low byte.
    reg [7 : 0] left, top;
    reg [15 : 0] count;
    always @*
    begin
        left = 0;
        if (clearing)
            {top, count} = {8'd0, 16'd57600};
        else
            case (frame_mode)
                0:
                    {top, count} = {8'd30, 16'd43200};
                1:
                    {top, count} = {8'd45, 16'd36000};
                2: begin
                    left = 40;
                    {top, count} = {8'd60, 16'd19200};
                end
                default:
                    {top, count} = {8'd20, 16'd48000};
            endcase
    end
    reg [8 : 0] window_byte;
    always @*
        case (index)
            0:
                window_byte = 9'h02a;
            2:
                window_byte = {1'b1, left};
            4:
                window_byte = {1'b1, 8'd239 - left};
            5:
                window_byte = 9'h02b;
            7:
                window_byte = {1'b1, top};
            9:
                window_byte = {1'b1, 8'd239 - top};
            10:
                window_byte = 9'h02c;
            default:
                window_byte = 9'h100;
        endcase

    // Consume a pixel only as its high byte enters the shifter. The low
    // byte then belongs to us, even if the source immediately stalls.
    wire shifting;
    wire [7 : 0] unused_received;
    wire [7 : 0] color = clearing ? 8'b0 : low ? saved : pixel[15 : 8];
    wire [8 : 0] tx = state == SETUP    ? setup_byte(index)
                      : state == WINDOW ? window_byte
                                        : {1'b1, color};
    wire launch = !reset && !shifting &&
                  (state == SETUP || state == WINDOW ||
                   (state == PIXELS && (clearing || low || pixel_valid)));
    assign pixel_ready =
               !reset && !shifting && state == PIXELS && !clearing && !low;
    // Keep setup, window parameters and RAMWR at 8.125 MHz on jumpers.
    // The shifter captures the divider on launch, so the last command
    // finishes at the slow rate even as the FSM advances to PIXELS.
    spi_byte #(.TIMER_BITS(2))
        shifter(.clk(clk),
                .reset(reset),
                .start(launch),
                .reload(state == PIXELS ? pixel_reload : 2'd3),
                .data(tx[7 : 0]),
                .miso(1'b0),
                .busy(shifting),
                .sclk(lcd_clk),
                .mosi(lcd_din),
                .received(unused_received));

    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            lcd_cs_n <= 1;
            lcd_dc <= 0;
            lcd_reset_n <= 0;
            lcd_bl <= 0;
            frame_mode <= 0;
        end
        else
        begin
            if (launch)
                lcd_dc <= tx[8];
            case (state)
                IDLE:
                    if (start)
                    begin
                        frame_mode <= mode;
                        clearing <= !lcd_bl || mode != frame_mode;
                        pixel_reload <= speed == 2 ? 0 : speed == 1 ? 1 : 3;
                        index <= 0;
                        delay <= RESET_LAST[WAIT_BITS - 1 : 0];
                        state <= lcd_bl ? SELECT : HOLD_RESET;
                    end
                HOLD_RESET:
                    if (delay != 0)
                        delay <= delay - 1'b1;
                    else
                    begin
                        lcd_reset_n <= 1;
                        delay <= WAIT_LAST[WAIT_BITS - 1 : 0];
                        state <= RECOVER;
                    end
                RECOVER:
                    if (delay != 0)
                        delay <= delay - 1'b1;
                    else
                        state <= SELECT;
                SELECT: begin
                    lcd_cs_n <= 0;
                    state <= lcd_bl ? WINDOW : SETUP;
                end
                SETUP:
                    if (launch)
                    begin
                        index <= index + 1'b1;
                        if (index == SLEEP_OUT)
                        begin
                            delay <= WAIT_LAST[WAIT_BITS - 1 : 0];
                            state <= WAKE;
                        end
                        if (index == DISPLAY_ON)
                        begin
                            index <= 0;
                            state <= WINDOW;
                        end
                    end
                WAKE:
                    // Start the wait after the SLP OUT byte leaves the pin.
                    if (!shifting)
                    begin
                        if (delay != 0)
                            delay <= delay - 1'b1;
                        else
                            state <= SETUP;
                    end
                WINDOW:
                    if (launch)
                    begin
                        if (index == 10)
                        begin
                            remaining <= count;
                            low <= 0;
                            index <= 0;
                            state <= PIXELS;
                        end
                        else
                            index <= index + 1'b1;
                    end
                PIXELS:
                    if (launch)
                    begin
                        low <= !low;
                        if (!low)
                            saved <= pixel[7 : 0];
                        else
                        begin
                            remaining <= remaining - 1'b1;
                            if (remaining == 1)
                            begin
                                state <= clearing ? WINDOW : DRAIN;
                                clearing <= 0;
                            end
                        end
                    end
                DRAIN:
                    if (!shifting)
                        state <= DESELECT;
                DESELECT: begin
                    lcd_cs_n <= 1;
                    lcd_dc <= 0;
                    lcd_bl <= 1;
                    state <= HOLD_CS;
                end
                // With IDLE and SELECT this leaves CS high for at least
                // three clocks (46 ns at 65 MHz) between transactions.
                HOLD_CS:
                    state <= IDLE;
                default:
                    state <= IDLE;
            endcase
        end
    end
endmodule
