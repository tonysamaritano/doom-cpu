// Push and pop are accepted transfers. The caller prevents underflow
// and overflow and may replace the front of a full queue on one edge.
module uart_byte_queue
    #(parameter integer DEPTH = 1)
    (input wire clk, reset, push, pop,
     input wire [7 : 0] data,
     output reg [7 : 0] front,
     output reg [$clog2(DEPTH + 1) - 1 : 0] level);
    always @(posedge clk)
    begin
        if (reset)
            level <= 0;
        else if (push != pop)
            level <= push ? level + 1'b1 : level - 1'b1;
    end

    // Keep the oldest byte in a register for the single-cycle MMIO reply.
    // The tail has one spare slot, so even a full simultaneous read and
    // write never depend on a memory's read-during-write behavior.
    generate
        if (DEPTH < 1 || (DEPTH & (DEPTH - 1)) != 0)
        begin : invalid_depth
            unsupported_uart_queue_depth invalid();
        end
        if (DEPTH == 1)
        begin : single
            always @(posedge clk)
                if (push)
                    front <= data;
        end
        if (DEPTH > 1)
        begin : buffered
            localparam integer INDEX_BITS = $clog2(DEPTH);
            reg [7 : 0] bytes[0 : DEPTH - 1];
            reg [INDEX_BITS - 1 : 0] head;
            wire [INDEX_BITS - 1 : 0] tail = head + level[INDEX_BITS - 1 : 0] -
                                             1'b1;
            wire direct = level == 0 || (pop && level == 1);
            always @(posedge clk)
            begin
                if (reset)
                    head <= 0;
                else if (pop && level > 1)
                begin
                    front <= bytes[head];
                    head <= head + 1'b1;
                end
                else if (push && direct)
                    front <= data;
                if (push && !direct)
                    bytes[tail] <= data;
            end
`ifdef UART_FORMAL
`include "uart_buffered_properties.svh"
`endif
        end
    endgenerate
endmodule
