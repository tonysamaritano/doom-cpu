// Host sends D to start and ? to read a coherent 40-byte DDR1 snapshot.
// Reuse the SoC UART. Poll DATA only when TX is idle between reports.
module ddr3_console
    #(parameter integer CLKS_PER_BIT = 723)
    (input wire clk, reset, rx,
     output wire tx, start,
     input wire calibrated,
     input wire [4 : 0] debug_state,
     input wire [3 : 0] phase,
     input wire [31 : 0] write_cycles, read_cycles, latency_cycles,
     input wire [23 : 0] fail_addr,
     input wire [127 : 0] fail_xor);

    reg [7 : 0] run_id;
    reg [319 : 0] packet;
    reg [5 : 0] remaining;
    reg reading;
    wire ready, valid;
    wire [23 : 0] unused_data;
    wire [7 : 0] data;
    wire sending = remaining != 0;
    wire [4 : 0] unused_events;
    uart #(.CLKS_PER_BIT(CLKS_PER_BIT))
        serial(.clk(clk),
               .reset(reset),
               .rx(rx),
               .tx(tx),
               .rx_available(unused_events[0]),
               .tx_ready(unused_events[1]),
               .rx_error(unused_events[2]),
               .rx_irq(unused_events[3]),
               .tx_irq(unused_events[4]),
               .req_valid(!reading),
               .req_write(sending),
               .req_word(1'b0),
               .req_mask(4'b0001),
               .req_data({24'b0, packet[7 : 0]}),
               .req_ready(ready),
               .rsp_valid(valid),
               .rsp_data({unused_data, data}));

    wire command = reading && valid;
    assign start = command && data == "D" && calibrated &&
                   (phase == 0 || phase == 6);
    always @(posedge clk)
    begin
        if (reset)
        begin
            run_id <= 0;
            remaining <= 0;
            reading <= 0;
        end
        else
        begin
            reading <= !reading && ready && !sending;
            if (start)
                run_id <= run_id + 1'b1;
            if (command && data == "?")
            begin
                packet <=
                    {fail_xor,    8'b0,         fail_addr,   latency_cycles,
                     read_cycles, write_cycles, run_id,      7'b0,
                     calibrated,  3'b0,         debug_state, 4'b0,
                     phase,       "1RDD"};
                remaining <= 40;
            end
            else if (sending && ready)
            begin
                packet <= packet >> 8;
                remaining <= remaining - 1'b1;
            end
        end
    end
endmodule
