// Integrate raw, paired voltage and current products at a fixed cadence.
// Each valid sample contains eight 12-bit channels, least significant
// first: input V/I, external V, core I, core V, BRAM V, aux V, die.
module power_meter
    #(parameter integer CLOCK_HZ = 65000000)
    (input wire clk, reset, valid,
     input wire[95 : 0] sample,
     input wire read,
     input wire [3 : 0] word,
     output reg [31 : 0] data);
`include "meter_regs.vh"
    localparam integer PERIOD = CLOCK_HZ / METER_HZ;
    reg [$clog2(PERIOD) - 1 : 0] divider;
    reg [23 : 0] board_product, core_product;
    reg [95 : 0] last;
    reg fresh, good, online;
    reg [31 : 0] epoch, samples;
    reg [63 : 0] board_sum, core_sum;

    // At a tick coinciding with a conversion, integrate the previous
    // pair and keep the new one for the next tick.
    always @(posedge clk)
    begin
        if (reset)
        begin
            divider <= 0;
            fresh <= 0;
            good <= 0;
            online <= 0;
            epoch <= 1;
            samples <= 0;
            board_sum <= 0;
            core_sum <= 0;
        end
        else
        begin
            divider <= divider + 1'b1;
            if (divider == PERIOD[$clog2(PERIOD) - 1 : 0] - 1'b1)
            begin
                divider <= 0;
                fresh <= 0;
                online <= fresh && good;
                if (fresh && good)
                begin
                    board_sum <= board_sum + {40'b0, board_product};
                    core_sum <= core_sum + {40'b0, core_product};
                    samples <= samples + 1'b1;
                end
                else if (online)
                    epoch <= epoch + 1'b1;
            end
            if (valid)
            begin
                fresh <= 1;
                last <= sample;
                // Reject an unconnected input, lost reference or clipped ADC.
                good <=
                    sample[11 : 0] >= 12'd2736 && sample[11 : 0] < 12'd4095 &&
                    sample[23 : 12] != 0 && sample[23 : 12] < 12'd4095 &&
                    sample[47 : 36] != 0 && sample[47 : 36] < 12'd4095 &&
                    sample[59 : 48] > 12'd1000 && sample[59 : 48] < 12'd1800;
                board_product <= sample[11 : 0] * sample[23 : 12];
                core_product <= sample[47 : 36] * sample[59 : 48];
            end
        end
    end

    // Reading the epoch latches every other word. Epoch zero indicates
    // no complete sample. A later acquisition starts a new interval.
    reg [63 : 0] saved_board, saved_core;
    reg [95 : 0] saved_sample;
    reg [31 : 0] saved_count;
    always @(posedge clk)
    begin
        if (read)
        begin
            case (word)
                METER_EPOCH: begin
                    data <= online ? epoch : 0;
                    saved_board <= board_sum;
                    saved_core <= core_sum;
                    saved_sample <= last;
                    saved_count <= samples;
                end
                METER_BOARD_LO:
                    data <= saved_board[31 : 0];
                METER_BOARD_HI:
                    data <= saved_board[63 : 32];
                METER_CORE_LO:
                    data <= saved_core[31 : 0];
                METER_CORE_HI:
                    data <= saved_core[63 : 32];
                METER_INPUT:
                    data <= {8'b0, saved_sample[23 : 0]};
                METER_EXTERNAL:
                    data <= {8'b0, saved_sample[47 : 24]};
                METER_CORE:
                    data <= {8'b0, saved_sample[71 : 48]};
                METER_DIE:
                    data <= {8'b0, saved_sample[95 : 72]};
                METER_COUNT:
                    data <= saved_count;
                default:
                    data <= 0;
            endcase
        end
    end
endmodule
