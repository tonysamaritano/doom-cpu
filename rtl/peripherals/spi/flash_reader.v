// Mode 0 serial NOR read. One aligned little-endian word per selection.
// Only the address is programmable. No transaction can send a write opcode.
module flash_reader
    #(parameter integer HALF_PERIOD = 2)
    (input wire clk, reset, req_valid,
     input wire [21 : 0] req_word,
     output wire req_ready, rsp_valid,
     output reg [31 : 0] rsp_data,
     input wire miso,
     output wire cs_n, sclk, mosi);
    localparam TIMER_BITS = HALF_PERIOD > 1 ? $clog2(HALF_PERIOD) : 1;
    localparam integer LAST = HALF_PERIOD - 1;
    localparam [3 : 0] IDLE = 0, COMMAND = 1, FIRST_DATA = 5, FINISH = 9;
    reg [3 : 0] phase;
    reg [31 : 0] header;
    reg response;
    wire busy;
    wire [7 : 0] received;
    assign cs_n = phase == IDLE;
    assign req_ready = !reset && cs_n;
    assign rsp_valid = !reset && response;

    // phase names the next byte. While the shifter runs, it owns the
    // previous byte. FINISH captures its last reply without another start.
    wire start = !reset && !cs_n && !busy && phase != FINISH;
    spi_byte #(.TIMER_BITS(TIMER_BITS))
        shifter(.clk(clk),
                .reset(reset),
                .start(start),
                .reload(LAST[TIMER_BITS - 1 : 0]),
                .data(header[31 : 24]),
                .miso(miso),
                .busy(busy),
                .sclk(sclk),
                .mosi(mosi),
                .received(received));

    always @(posedge clk)
    begin
        if (reset)
        begin
            phase <= IDLE;
            header <= 0;
            response <= 0;
            rsp_data <= 0;
        end
        else
        begin
            response <= 0;
            if (cs_n)
            begin
                if (req_valid)
                begin
                    header <= {8'h03, req_word, 2'b00};
                    phase <= COMMAND;
                end
            end
            else if (!busy)
            begin
                if (phase > FIRST_DATA)
                    rsp_data <= {received, rsp_data[31 : 8]};
                if (phase == FINISH)
                begin
                    response <= 1;
                    phase <= IDLE;
                end
                else
                begin
                    header <= {header[23 : 0], 8'b0};
                    phase <= phase + 1'b1;
                end
            end
        end
    end
endmodule
