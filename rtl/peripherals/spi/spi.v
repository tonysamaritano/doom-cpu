// Mode 0 master. A DATA store starts one MSB-first, full-duplex byte.
module spi
    #(parameter integer HALF_PERIOD = 2)
    (input wire clk, reset, miso,
     output reg sclk, cs_n, dc,
     output wire mosi,
     input wire req_valid, req_write,
     input wire [1 : 0] req_word,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire req_ready, rsp_valid,
     output reg [31 : 0] rsp_data);
    localparam DATA = 2'd0, STATUS = 2'd1, CONTROL = 2'd2;
    localparam TIMER_BITS = HALF_PERIOD > 1 ? $clog2(HALF_PERIOD) : 1;
    localparam integer LAST = HALF_PERIOD - 1;
    localparam [TIMER_BITS - 1 : 0] RELOAD = LAST[TIMER_BITS - 1 : 0];
    reg pending, busy, rx_bit;
    reg [TIMER_BITS - 1 : 0] timer;
    reg [2 : 0] bit_count;
    reg [7 : 0] shift, received;
    wire write_byte = req_write && req_mask[0];
    assign req_ready = !reset && !(busy && write_byte &&
                                   (req_word == DATA || req_word == CONTROL));
    wire accept = req_valid && req_ready;
    assign rsp_valid = !reset && pending;
    assign mosi = busy && shift[7];
    always @(posedge clk)
    begin
        if (reset)
        begin
            busy <= 0;
            rx_bit <= 0;
            sclk <= 0;
            cs_n <= 1;
            dc <= 0;
            pending <= 0;
            shift <= 0;
            received <= 0;
            timer <= 0;
            bit_count <= 0;
            rsp_data <= 0;
        end
        else
        begin
            pending <= accept;
            if (accept)
            begin
                rsp_data <= 0;
                if (!req_write && req_mask[0])
                begin
                    case (req_word)
                        DATA:
                            rsp_data <= {24'b0, received};
                        STATUS:
                            rsp_data <= {30'b0, busy, !busy};
                        CONTROL:
                            rsp_data <= {30'b0, dc, !cs_n};
                        default:
                            rsp_data <= 0;
                    endcase
                end
                if (write_byte && req_word == CONTROL)
                begin
                    cs_n <= !req_data[0];
                    dc <= req_data[1];
                end
                if (write_byte && req_word == DATA)
                begin
                    shift <= req_data[7 : 0];
                    busy <= 1;
                    timer <= RELOAD;
                    bit_count <= 0;
                end
            end
            if (busy)
            begin
                if (timer != 0)
                    timer <= timer - 1'b1;
                else
                begin
                    timer <= RELOAD;
                    sclk <= !sclk;
                    if (!sclk)
                        rx_bit <= miso;
                    else
                    begin
                        shift <= {shift[6 : 0], rx_bit};
                        bit_count <= bit_count + 1'b1;
                        if (bit_count == 7)
                        begin
                            received <= {shift[6 : 0], rx_bit};
                            busy <= 0;
                        end
                    end
                end
            end
        end
    end
endmodule
