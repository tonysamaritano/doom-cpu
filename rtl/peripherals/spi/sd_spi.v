// Independent mode-0 socket. Stores to DATA start one byte. A following
// read waits for its last falling edge. No operation waits for the card.
module sd_spi
    (input wire clk, reset, miso,
     output wire sclk, mosi,
     output reg cs_n,
     input wire req_valid, req_write,
     input wire [1 : 0] req_word,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire req_ready, rsp_valid,
     output reg [31 : 0] rsp_data);
    localparam DATA = 2'd0, CONTROL = 2'd2, DIVIDER = 2'd3;
    wire busy, active_mosi;
    reg pending;
    reg [7 : 0] reload;
    wire [7 : 0] received;
    assign req_ready = !reset && !busy;
    wire accept = req_valid && req_ready;
    wire store = accept && req_write && req_mask[0];
    assign rsp_valid = !reset && pending;
    assign mosi = !busy || active_mosi;
    spi_byte #(.TIMER_BITS(8))
        shifter(.clk(clk),
                .reset(reset),
                .start(store && req_word == DATA),
                .reload(reload),
                .data(req_data[7 : 0]),
                .miso(miso),
                .busy(busy),
                .sclk(sclk),
                .mosi(active_mosi),
                .received(received));
    always @(posedge clk)
    begin
        if (reset)
        begin
            pending <= 0;
            cs_n <= 1;
            reload <= 8'hff;
            rsp_data <= 0;
        end
        else
        begin
            pending <= accept;
            if (store && req_word == CONTROL)
                cs_n <= !req_data[0];
            if (store && req_word == DIVIDER)
                reload <= req_data[7 : 0] == 0 ? 8'd1 : req_data[7 : 0];
            rsp_data <= 0;
            if (accept && !req_write && req_mask[0])
            begin
                case (req_word)
                    DATA:
                        rsp_data <= {24'b0, received};
                    CONTROL:
                        rsp_data <= {31'b0, !cs_n};
                    DIVIDER:
                        rsp_data <= {24'b0, reload};
                    default:
                        rsp_data <= 0;
                endcase
            end
        end
    end
    wire unused = |{req_data[31 : 8], req_mask[3 : 1]};
endmodule
