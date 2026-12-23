// Full-duplex 8N1. req_word selects DATA (0) or STATUS (1) after chip select.
// CLKS_PER_BIT is the rounded clock/baud ratio, at least four clocks.
module uart
    #(parameter integer CLKS_PER_BIT = 16)
    (input wire clk, reset, rx,
     output wire tx,
     input wire req_valid, req_write, req_word,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire req_ready, rsp_valid,
     output reg [31 : 0] rsp_data);
    localparam COUNT_BITS = $clog2(CLKS_PER_BIT);
    localparam integer FULL_COUNT = CLKS_PER_BIT - 1,
                       HALF_COUNT = CLKS_PER_BIT / 2 - 1;
    localparam [COUNT_BITS - 1 : 0] BIT_DELAY = FULL_COUNT[COUNT_BITS - 1 : 0];
    localparam [COUNT_BITS - 1 : 0] HALF_DELAY = HALF_COUNT[COUNT_BITS - 1 : 0];
    reg pending, tx_full, rx_full, overrun, framing;
    reg [7 : 0] tx_byte, rx_byte;
    // The byte-wide data and status registers ignore the other bus lanes.
    wire [26 : 0] unused_upper_lanes = {req_mask[3 : 1], req_data[31 : 8]};
    wire tx_write = req_write && !req_word && req_mask[0];
    assign req_ready = !reset && !(tx_write && tx_full);
    wire accept = req_valid && req_ready;
    wire pop = accept && !req_write && !req_word && req_mask[0];
    wire clear_errors = accept && req_write && req_word && req_mask[0];
    assign rsp_valid = !reset && pending;

    reg [9 : 0] tx_shift;
    reg [3 : 0] tx_left;
    reg [COUNT_BITS - 1 : 0] tx_timer;
    assign tx = tx_shift[0];
    always @(posedge clk)
    begin
        if (reset)
        begin
            pending <= 0;
            rsp_data <= 0;
            tx_full <= 0;
            tx_shift <= 10'h3ff;
            tx_left <= 0;
            tx_timer <= 0;
        end
        else
        begin
            pending <= accept;
            if (accept)
            begin
                rsp_data <= 0;
                if (!req_write && req_mask[0])
                begin
                    if (req_word)
                        rsp_data <=
                            {28'b0, framing, overrun, rx_full, !tx_full};
                    else if (rx_full)
                        rsp_data <= {24'b0, rx_byte};
                end
                if (tx_write)
                begin
                    tx_byte <= req_data[7 : 0];
                    tx_full <= 1;
                end
            end
            if (tx_left == 0)
            begin
                if (tx_full)
                begin
                    tx_shift <= {1'b1, tx_byte, 1'b0};
                    tx_left <= 10;
                    tx_timer <= BIT_DELAY;
                    tx_full <= 0;
                end
            end
            else if (tx_timer != 0)
                tx_timer <= tx_timer - 1'b1;
            else
            begin
                tx_shift <= {1'b1, tx_shift[9 : 1]};
                tx_left <= tx_left - 1'b1;
                tx_timer <= BIT_DELAY;
            end
        end
    end

    // Only the second synchronizer stage feeds the receiver.
    (* async_reg = "true" *) reg rx_meta, rx_sync;
    always @(posedge clk)
    begin
        if (reset)
        begin
            rx_meta <= 1;
            rx_sync <= 1;
        end
        else
        begin
            rx_meta <= rx;
            rx_sync <= rx_meta;
        end
    end

    localparam [2 : 0] IDLE = 0, START = 1, DATA = 2, STOP = 3, WAIT_HIGH = 4;
    reg [2 : 0] state, bit_index;
    reg [7 : 0] rx_shift;
    reg [COUNT_BITS - 1 : 0] rx_timer;
    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            rx_full <= 0;
            overrun <= 0;
            framing <= 0;
            rx_timer <= 0;
            bit_index <= 0;
        end
        else
        begin
            if (pop)
                rx_full <= 0;
            if (clear_errors)
            begin
                if (req_data[2])
                    overrun <= 0;
                if (req_data[3])
                    framing <= 0;
            end
            case (state)
                IDLE:
                    if (!rx_sync)
                    begin
                        state <= START;
                        rx_timer <= HALF_DELAY;
                    end
                WAIT_HIGH:
                    if (rx_sync)
                        state <= IDLE;
                default: begin
                    if (rx_timer != 0)
                        rx_timer <= rx_timer - 1'b1;
                    else
                    begin
                        rx_timer <= BIT_DELAY;
                        case (state)
                            START: begin
                                state <= rx_sync ? IDLE : DATA;
                                bit_index <= 0;
                            end
                            DATA: begin
                                rx_shift[bit_index] <= rx_sync;
                                bit_index <= bit_index + 1'b1;
                                if (bit_index == 7)
                                    state <= STOP;
                            end
                            default: begin
                                state <= rx_sync ? IDLE : WAIT_HIGH;
                                if (!rx_sync)
                                    framing <= 1;
                                else if (rx_full && !pop)
                                    overrun <= 1;
                                else
                                begin
                                    rx_byte <= rx_shift;
                                    rx_full <= 1;
                                end
                            end
                        endcase
                    end
                end
            endcase
        end
    end
endmodule
