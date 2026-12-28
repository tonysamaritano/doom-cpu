// Write-only 8080 interface, 480x320 in landscape. Leave power and VCOM
// at the panel's reset values.
module tft_8080
    #(parameter integer CLOCK_HZ = 0)
    (input wire clk, reset, start,
     output wire busy,
     output reg initialized,
     input wire valid, last,
     input wire [15 : 0] pixel,
     output wire ready,
     output reg [7 : 0] data,
     output reg wr_n, cs_n, dc, reset_n);
    if (CLOCK_HZ <= 0)
    begin : invalid_clock
        clock_hz_must_be_positive invalid();
    end

    // HSD 3.5-inch gamma 2.2 (MCUFRIEND_kbv, GAMMA9486 profile 3).
    // Each polarity starts with a command followed by 15 data bytes.
    localparam [255 : 0]
        GAMMA = {128'he0_0f_1f_1c_0c_0f_08_48_98_37_0a_13_04_11_0d_00,
                 128'he1_0f_32_2e_0b_0d_05_47_75_37_06_10_03_24_20_00};

    function [8 : 0] gamma_command;
        input [5 : 0] offset;
        gamma_command = {offset[3 : 0] != 0, GAMMA[255 - offset * 8 -: 8]};
    endfunction

    // Fill the whole display once. Later updates leave both gutters black.
    localparam [5 : 0] SLEEP_OUT = 0, GAMMA_START = 5,
                       WINDOW = GAMMA_START + 32, WRITE = WINDOW + 10;
    function [8 : 0] command;
        input [5 : 0] step;
        input live;
        case (step)
            SLEEP_OUT:
                command = 9'h011;
            1:
                command = 9'h03a;
            2:
                command = 9'h155; // RGB565
            3:
                command = 9'h036;
            4:
                command = 9'h128; // MV, BGR
            WINDOW:
                command = 9'h02a;
            WINDOW + 1, WINDOW + 6, WINDOW + 7:
                command = 9'h100;
            WINDOW + 2:
                command = live ? 9'h11b : 9'h100;
            WINDOW + 3, WINDOW + 8:
                command = 9'h101;
            WINDOW + 4:
                command = live ? 9'h1c4 : 9'h1df;
            WINDOW + 5:
                command = 9'h02b;
            WINDOW + 9:
                command = 9'h13f;
            WRITE:
                command = 9'h02c;
            default:
                command = gamma_command(step - GAMMA_START);
        endcase
    endfunction

    localparam integer MS = (CLOCK_HZ + 999) / 1000;
    localparam integer RESET_TICKS = 20 * MS, PAUSE_TICKS = 150 * MS;
    localparam integer WIDTH = $clog2(PAUSE_TICKS + 1);
    localparam [2 : 0] IDLE = 0, HOLD_RESET = 1, SETUP = 2, HIGH = 3, LOW = 4,
                       DISPLAY_ON = 5, FINISH = 6;
    reg [2 : 0] state;
    // At 65 MHz allow 508 ns per phase for commands, arguments and
    // changes of D/C. Keep the pixel stream at six clocks per byte.
    localparam [6 : 0] CONTROL = 33, PIXEL = 2;
    reg [6 : 0] phase;
    reg control;
    reg [5 : 0] step;
    reg [WIDTH - 1 : 0] delay_count;
    reg [7 : 0] lower;
    reg final_pixel;
    assign busy = state != IDLE;
    wire available = phase == 0 && delay_count == 0;
    assign ready = available && state == HIGH;

    // Setup, WR low and hold have equal duration. All pins are registered.
    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            initialized <= 0;
            delay_count <= 0;
            phase <= 0;
            control <= 0;
            wr_n <= 1;
            cs_n <= 1;
            reset_n <= 0;
            dc <= 0;
            data <= 0;
        end
        else if (phase != 0)
        begin
            phase <= phase - 1'b1;
            if (phase == (control ? CONTROL << 1 : PIXEL << 1))
                wr_n <= 0;
            if (phase == (control ? CONTROL : PIXEL))
                wr_n <= 1;
        end
        else if (delay_count != 0)
            delay_count <= delay_count - 1'b1;
        else
        begin
            case (state)
                IDLE:
                    if (start)
                    begin
                        if (initialized)
                        begin
                            step <= WINDOW;
                            state <= SETUP;
                        end
                        else
                        begin
                            delay_count <= RESET_TICKS[WIDTH - 1 : 0];
                            state <= HOLD_RESET;
                        end
                    end
                HOLD_RESET: begin
                    reset_n <= 1;
                    delay_count <= PAUSE_TICKS[WIDTH - 1 : 0];
                    step <= SLEEP_OUT;
                    state <= SETUP;
                end
                SETUP: begin
                    cs_n <= 0;
                    {dc, data} <= command(step, initialized);
                    control <= 1;
                    phase <= CONTROL * 3 - 1;
                    if (step == SLEEP_OUT)
                        delay_count <= PAUSE_TICKS[WIDTH - 1 : 0];
                    if (step == WRITE)
                        state <= HIGH;
                    else
                        step <= step + 1'b1;
                end
                HIGH:
                    if (valid)
                    begin
                        dc <= 1;
                        data <= pixel[15 : 8];
                        lower <= pixel[7 : 0];
                        final_pixel <= last;
                        // Only the first high byte switches D/C from RAMWR.
                        control <= !dc;
                        phase <= !dc ? CONTROL * 3 - 1 : PIXEL * 3 - 1;
                        state <= LOW;
                    end
                LOW: begin
                    data <= lower;
                    control <= 0;
                    phase <= PIXEL * 3 - 1;
                    state <= !final_pixel  ? HIGH
                             : initialized ? FINISH
                                           : DISPLAY_ON;
                end
                DISPLAY_ON: begin
                    {dc, data} <= 9'h029;
                    control <= 1;
                    phase <= CONTROL * 3 - 1;
                    state <= FINISH;
                end
                default: begin
                    cs_n <= 1;
                    initialized <= 1;
                    state <= IDLE;
                end
            endcase
        end
    end
endmodule
