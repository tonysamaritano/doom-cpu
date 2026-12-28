// Full-duplex 8N1. req_word selects DATA (0) or STATUS (1) after chip select.
// CLKS_PER_BIT is the rounded clock/baud ratio, at least four clocks.
module uart
    #(parameter integer CLKS_PER_BIT = 16, RX_DEPTH = 1, RX_TRIGGER = 1,
                        TX_DEPTH = 1, TX_TRIGGER = 0)
    (input wire clk, reset, rx,
     output wire tx,
     output wire rx_available, rx_irq, tx_ready, tx_irq, rx_error,
     input wire req_valid, req_write, req_word,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire req_ready, rsp_valid,
     output reg [31 : 0] rsp_data);
    localparam COUNT_BITS = $clog2(CLKS_PER_BIT);
`include "uart_status.vh"
    localparam integer FULL_COUNT = CLKS_PER_BIT - 1,
                       HALF_COUNT = CLKS_PER_BIT / 2 - 1;
    localparam [COUNT_BITS - 1 : 0] BIT_DELAY = FULL_COUNT[COUNT_BITS - 1 : 0];
    localparam [COUNT_BITS - 1 : 0] HALF_DELAY = HALF_COUNT[COUNT_BITS - 1 : 0];
    reg pending, overrun, framing;
    wire [7 : 0] tx_byte, rx_byte;
    localparam integer TX_BITS = $clog2(TX_DEPTH + 1);
    wire [TX_BITS - 1 : 0] tx_level;
    wire tx_full = tx_level == TX_DEPTH[TX_BITS - 1 : 0];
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
    // A full queue keeps DATA stalled on the transfer edge. Space becomes
    // visible on the following cycle, just as for the one-byte register.
    wire tx_pop = !reset && tx_left == 0 && tx_level != 0;
    wire tx_push = accept && tx_write;
    uart_byte_queue #(.DEPTH(TX_DEPTH))
        transmit(.clk(clk),
                 .reset(reset),
                 .push(tx_push),
                 .data(req_data[7 : 0]),
                 .pop(tx_pop),
                 .front(tx_byte),
                 .level(tx_level));
    wire tx_idle;
    generate
        if (TX_TRIGGER < 0 || TX_TRIGGER >= TX_DEPTH)
        begin : invalid_tx_trigger
            unsupported_tx_trigger invalid();
        end
        else if (TX_DEPTH == 1)
        begin : holding
            assign tx_irq = tx_ready;
            assign tx_idle = 0;
        end
        else
        begin : queued
            assign tx_irq = !reset && tx_level <= TX_TRIGGER[TX_BITS - 1 : 0];
            assign tx_idle = tx_level == 0 && tx_left == 0;
        end
    endgenerate
    assign tx = tx_shift[0];
    wire [31 : 0] status;
    assign status[31 : STATUS_BITS] = 0;
    assign status[TX_IDLE_BIT] = tx_idle;
    assign status[FRAMING_BIT] = framing;
    assign status[OVERRUN_BIT] = overrun;
    assign status[RX_VALID_BIT] = rx_available;
    assign status[TX_READY_BIT] = tx_ready;
    always @(posedge clk)
    begin
        if (reset)
        begin
            pending <= 0;
            rsp_data <= 0;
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
                        rsp_data <= status;
                    else if (rx_available)
                        rsp_data <= {24'b0, rx_byte};
                end
            end
            if (tx_left == 0)
            begin
                if (tx_level != 0)
                begin
                    tx_shift <= {1'b1, tx_byte, 1'b0};
                    tx_left <= 10;
                    tx_timer <= BIT_DELAY;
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
    wire [LEVEL_BITS - 1 : 0] level;
    assign rx_available = !reset && level != 0;
    wire arrival = state == STOP && rx_timer == 0 && rx_sync;
    wire room = level != RX_DEPTH[LEVEL_BITS - 1 : 0] || pop;
    wire push = !reset && arrival && room;
    uart_byte_queue #(.DEPTH(RX_DEPTH))
        receive(.clk(clk),
                .reset(reset),
                .push(push),
                .data(rx_shift),
                .pop(pop),
                .front(rx_byte),
                .level(level));

    // Only the interrupt is batched. A poll or an active drain can read
    // every byte immediately. Two quiet 8N1 frames release a short batch.
    generate
        if (RX_TRIGGER < 1 || RX_TRIGGER > RX_DEPTH)
        begin : invalid_trigger
            unsupported_rx_trigger invalid();
        end
        else if (RX_TRIGGER == 1)
        begin : immediate
            assign rx_irq = rx_available;
        end
        else
        begin : batched
            localparam integer QUIET = 20 * CLKS_PER_BIT;
            localparam integer QUIET_BITS = $clog2(QUIET);
            localparam integer RELOAD = QUIET - 1;
            // A nonnegative count holds ticks left minus one. Underflow
            // sets the quiet bit directly on the interrupt path.
            reg [QUIET_BITS : 0] rx_wait;
            wire quiet = rx_wait[QUIET_BITS];
            always @(posedge clk)
                if (reset)
                    rx_wait <= {QUIET_BITS + 1{1'b1}};
                else if (push)
                    rx_wait <= RELOAD[QUIET_BITS : 0];
                else if (!quiet)
                    rx_wait <= rx_wait - 1'b1;
            assign rx_irq = rx_available &&
                            (level >= RX_TRIGGER[LEVEL_BITS - 1 : 0] || quiet);
`ifdef UART_FORMAL
`include "uart_batched_properties.svh"
`endif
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
                if (req_data[OVERRUN_BIT])
                    overrun <= 0;
                if (req_data[FRAMING_BIT])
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
