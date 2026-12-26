// Full-duplex 8N1. req_word selects DATA (0) or STATUS (1) after chip select.
// CLKS_PER_BIT is the rounded clock/baud ratio, at least four clocks.
module uart
    #(parameter integer CLKS_PER_BIT = 16, RX_DEPTH = 1, RX_TRIGGER = 1)
    (input wire clk, reset, rx,
     output wire tx,
     output wire rx_available, rx_irq, tx_ready, rx_error,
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
    reg pending, tx_full, overrun, framing;
    reg [7 : 0] tx_byte, rx_byte;
    // The byte-wide data and status registers ignore the other bus lanes.
    wire [26 : 0] unused_upper_lanes = {req_mask[3 : 1], req_data[31 : 8]};
    wire tx_write = req_write && !req_word && req_mask[0];
    assign req_ready = !reset && !(tx_write && tx_full);
    wire accept = req_valid && req_ready;
    wire pop = accept && !req_write && !req_word && req_mask[0] && rx_available;
    wire clear_errors = accept && req_write && req_word && req_mask[0];
    assign rsp_valid = !reset && pending;
    assign tx_ready = !reset && !tx_full;
    assign rx_error = !reset && (overrun || framing);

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
                            {28'b0, framing, overrun, rx_available, tx_ready};
                    else if (rx_available)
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
    localparam integer LEVEL_BITS = $clog2(RX_DEPTH + 1);
    reg [LEVEL_BITS - 1 : 0] level;
    assign rx_available = !reset && level != 0;
    wire arrival = state == STOP && rx_timer == 0 && rx_sync;
    wire room = level != RX_DEPTH[LEVEL_BITS - 1 : 0] || pop;
    wire push = !reset && arrival && room;
    always @(posedge clk)
    begin
        if (reset)
            level <= 0;
        else if (push != pop)
            level <= push ? level + 1'b1 : level - 1'b1;
    end

    // Only the interrupt is batched. A poll or an active drain can read
    // every byte immediately. Two quiet 8N1 frames release a short batch.
    localparam integer QUIET = 20 * CLKS_PER_BIT;
    localparam integer QUIET_BITS = $clog2(QUIET + 1);
    reg [QUIET_BITS - 1 : 0] rx_wait;
    generate
        if (RX_TRIGGER == 1)
        begin : immediate
            assign rx_irq = rx_available;
        end
        else
        begin : batched
            always @(posedge clk)
                if (reset)
                    rx_wait <= 0;
                else if (push)
                    rx_wait <= QUIET[QUIET_BITS - 1 : 0];
                else if (rx_wait != 0)
                    rx_wait <= rx_wait - 1'b1;
            assign rx_irq = rx_available &&
                            (level >= RX_TRIGGER[LEVEL_BITS - 1 : 0] ||
                             rx_wait == 0);
        end
    endgenerate

    // Keep the oldest byte in a register for the single-cycle MMIO reply.
    // The tail has one spare slot, so even a full simultaneous read and
    // write never depend on a memory's read-during-write behavior.
    localparam integer INDEX_BITS = RX_DEPTH > 1 ? $clog2(RX_DEPTH) : 1;
    reg [7 : 0] bytes[0 : RX_DEPTH - 1];
    reg [INDEX_BITS - 1 : 0] head;
    generate
        if (RX_DEPTH < 1 || (RX_DEPTH & (RX_DEPTH - 1)) != 0)
        begin : invalid_depth
            unsupported_rx_depth invalid();
        end
        else if (RX_TRIGGER < 1 || RX_TRIGGER > RX_DEPTH)
        begin : invalid_trigger
            unsupported_rx_trigger invalid();
        end
        else if (RX_DEPTH == 1)
        begin : single
            always @(posedge clk)
                if (push)
                    rx_byte <= rx_shift;
        end
        else
        begin : buffered
            wire [INDEX_BITS - 1 : 0] tail = head + level[INDEX_BITS - 1 : 0] -
                                             1'b1;
            wire direct = !rx_available || (pop && level == 1);
            always @(posedge clk)
            begin
                if (reset)
                    head <= 0;
                else if (pop && level > 1)
                begin
                    rx_byte <= bytes[head];
                    head <= head + 1'b1;
                end
                else if (push && direct)
                    rx_byte <= rx_shift;
                if (push && !direct)
                    bytes[tail] <= rx_shift;
            end
        end
    endgenerate

    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            overrun <= 0;
            framing <= 0;
            rx_timer <= 0;
            bit_index <= 0;
        end
        else
        begin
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
                                else if (!room)
                                    overrun <= 1;
                            end
                        endcase
                    end
                end
            endcase
        end
    end
endmodule
