// Write-only 8080 interface, 480x320 in landscape. Use the common DCS
// commands only. Leave power, gamma and VCOM at the panel's reset values.
module tft_8080
    #(parameter integer CLOCK_HZ = 65000000)
    (input wire clk, reset, start,
     output wire busy,
     output reg initialized,
     input wire valid, last,
     input wire [15 : 0] pixel,
     output wire ready,
     output reg [7 : 0] data,
     output reg wr_n, cs_n, dc, reset_n);

    // Fill the whole display once. Later updates leave both gutters black.
    localparam [3 : 0] SLEEP_OUT = 0, WINDOW = 5, WRITE = 15;
    function [8 : 0] command;
        input [3 : 0] step;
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
            6, 11, 12:
                command = 9'h100;
            7:
                command = live ? 9'h11b : 9'h100;
            8, 13:
                command = 9'h101;
            9:
                command = live ? 9'h1c4 : 9'h1df;
            10:
                command = 9'h02b;
            14:
                command = 9'h13f;
            default:
                command = 9'h02c;
        endcase
    endfunction

    localparam integer MS = (CLOCK_HZ + 999) / 1000;
    localparam integer WIDTH = $clog2(150 * MS + 1);
    localparam integer RESET_TICKS = 20 * MS, PAUSE_TICKS = 150 * MS;
    localparam [2 : 0] IDLE = 0, HOLD_RESET = 1, SETUP = 2, HIGH = 3, LOW = 4,
                       DISPLAY_ON = 5, FINISH = 6;
    reg [2 : 0] state, phase;
    reg [3 : 0] step;
    reg [WIDTH - 1 : 0] delay_count;
    reg [7 : 0] lower;
    reg final_pixel;
    assign busy = state != IDLE;
    wire available = phase == 0 && delay_count == 0;
    assign ready = available && state == HIGH;

    // Six clocks per byte at 65 MHz: two setup, two WR low, two hold.
    // All pins are registered. Wait for the last hold before releasing CS.
    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            initialized <= 0;
            delay_count <= 0;
            phase <= 0;
            wr_n <= 1;
            cs_n <= 1;
            reset_n <= 0;
            dc <= 0;
            data <= 0;
        end
        else if (phase != 0)
        begin
            phase <= phase - 1'b1;
            if (phase == 4)
                wr_n <= 0;
            if (phase == 2)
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
                    phase <= 5;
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
                        phase <= 5;
                        state <= LOW;
                    end
                LOW: begin
                    data <= lower;
                    phase <= 5;
                    state <= !final_pixel  ? HIGH
                             : initialized ? FINISH
                                           : DISPLAY_ON;
                end
                DISPLAY_ON: begin
                    {dc, data} <= 9'h029;
                    phase <= 5;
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
