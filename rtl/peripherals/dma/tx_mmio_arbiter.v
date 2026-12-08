// Share peripheral MMIO between ordinary CPU requests and DMA byte stores.
// A stalled offer retains its owner. Replies return to the accepting master.
module tx_mmio_arbiter
    #(parameter integer FIXED_RESPONSE = 0)
    (input wire clk, reset,
     input wire cpu_valid, dma_valid, bus_ready, bus_rsp_valid,
     output wire cpu_ready, dma_ready, bus_valid, select_dma, cpu_rsp_valid);
    reg prefer_dma, locked, held_dma, outstanding, owner_dma;
    // A fixed next-cycle response can overlap any new acceptance. Otherwise
    // wait for the outstanding slot to clear on the response clock edge.
    wire enabled;
    generate
        if (FIXED_RESPONSE != 0)
            assign enabled = !reset;
        else
            assign enabled = !reset && !outstanding;
    endgenerate
    assign select_dma =
               locked ? held_dma : dma_valid && (!cpu_valid || prefer_dma);
    assign bus_valid = enabled && (cpu_valid || dma_valid);
    assign dma_ready = enabled && select_dma && bus_ready;
    assign cpu_ready = enabled && !select_dma && bus_ready;
    assign cpu_rsp_valid = !reset && bus_rsp_valid && !owner_dma;
    always @(posedge clk)
    begin
        if (reset)
        begin
            locked <= 0;
            held_dma <= 0;
            prefer_dma <= 0;
            outstanding <= 0;
            owner_dma <= 0;
        end
        else
        begin
            if (bus_rsp_valid)
                outstanding <= 0;
            if (bus_valid)
            begin
                locked <= !bus_ready;
                held_dma <= select_dma;
                if (bus_ready)
                begin
                    outstanding <= 1;
                    owner_dma <= select_dma;
                    prefer_dma <= !select_dma;
                end
            end
        end
    end
endmodule
