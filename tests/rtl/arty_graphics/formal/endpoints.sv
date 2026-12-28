// FIFO safety is checked separately on the 16 x 71 implementation. Project
// its trace onto an arbitrary command ordinal and the only possible read
// (the youngest command, if any). Both ends may stall arbitrarily. Other
// writes may be ANY legal writes. The bridge must preserve every bit
// before and after the FIFO, including on a simultaneous push and pop.
module async_fifo
    #(parameter integer WIDTH = 71, ADDR_BITS = 4)
    (input wire wr_clk, wr_reset, wr_valid,
     output wire wr_ready,
     input wire [WIDTH - 1 : 0] wr_data,
     input wire rd_clk, rd_reset,
     output wire rd_valid,
     input wire rd_ready,
     output wire [WIDTH - 1 : 0] rd_data);
    (* anyseq *) reg space, visible;
    (* anyseq *) reg [WIDTH - 1 : 0] posted;
    reg [ADDR_BITS : 0] pushes, pops;
    reg read_in, read_out;
    (* anyconst *) reg [ADDR_BITS : 0] tag;
    reg [WIDTH - 1 : 0] barrier, saved;
    wire [ADDR_BITS : 0] depth = pushes - pops;
    wire waiting = read_in != read_out;
    wire head_read = waiting && depth == 1;
    assign wr_ready = !wr_reset && depth < (1 << ADDR_BITS) && space;
    assign rd_valid = !rd_reset && depth != 0 && visible;
    assign rd_data = tag == pops ? saved : head_read ? barrier : posted;
    always @*
    begin
        assume (!posted[70] && posted[68]);
        if (posted[69])
            assume (posted[37 : 36] == 0 && posted[41 : 36] <= 6'h38 &&
                    posted[35 : 32] == 4'hf);
    end
    always @(posedge wr_clk)
        if (wr_reset)
        begin
            pushes <= 0;
            read_in <= 0;
        end
        else if (wr_valid && wr_ready)
        begin
            pushes <= pushes + 1'b1;
            if (tag == pushes)
                saved <= wr_data;
            if (!wr_data[68])
            begin
                barrier <= wr_data;
                read_in <= !read_in;
            end
        end
    always @(posedge rd_clk)
        if (rd_reset)
        begin
            pops <= 0;
            read_out <= 0;
        end
        else if (rd_valid && rd_ready)
        begin
            pops <= pops + 1'b1;
            if (head_read)
                read_out <= !read_out;
        end
endmodule

// Single-cycle replies from the SRAM and TP1. Keep TP1's permission
// decoder and allow arbitrary backpressure, data and competing SRAM use.
module sram
    #(parameter integer WORDS = 4096)
    (input wire clk, reset, req_valid, req_write,
     input wire [$clog2(WORDS) - 1 : 0] word_address,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire rsp_valid,
     output wire [31 : 0] rsp_data);
    wire [$clog2(WORDS) + 36 : 0] payload = {req_write, word_address, req_mask,
                                             req_data};
    reg pending;
    always @(posedge clk)
        pending <= !reset && req_valid;
    assign rsp_valid = !reset && pending;
    assign rsp_data = $anyseq;
endmodule

module texel_pipeline_v1
    #(parameter [31 : 0] SRAM_BASE = 0, SRAM_MASK = 0)
    (input wire clk, reset,
     input wire mmio_req_valid, mmio_req_write,
     input wire [5 : 0] mmio_req_addr,
     input wire [3 : 0] mmio_req_mask,
     input wire [31 : 0] mmio_req_data,
     output wire mmio_req_ready, mmio_req_can_fault, mmio_rsp_valid,
     output reg mmio_rsp_fault,
     output wire [31 : 0] mmio_rsp_data,
     output wire sram_req_valid, sram_req_write,
     output wire [31 : 0] sram_req_addr, sram_req_data,
     output wire [3 : 0] sram_req_mask,
     input wire sram_req_ready, sram_rsp_valid,
     input wire [31 : 0] sram_rsp_data,
     input wire sram_snoop_valid,
     input wire [31 : 8] sram_snoop_base,
     input wire [3 : 0] sram_snoop_mask);
    wire [42 : 0] payload = {mmio_req_write, mmio_req_addr, mmio_req_mask,
                             mmio_req_data};
    texel_pipeline_v1_access access(.addr(mmio_req_addr),
                                    .write(mmio_req_write),
                                    .mask(mmio_req_mask),
                                    .fault(mmio_req_can_fault));
    (* anyseq *) reg ready;
    reg pending;
    assign mmio_req_ready = !reset && ready;
    assign mmio_rsp_valid = !reset && pending;
    always @(posedge clk)
    begin
        pending <= mmio_req_valid && mmio_req_ready;
        mmio_rsp_fault <= mmio_req_can_fault;
    end
    assign mmio_rsp_data = $anyseq;
    assign sram_req_valid = $anyseq;
    assign sram_req_write = $anyseq;
    assign sram_req_addr = $anyseq;
    assign sram_req_mask = $anyseq;
    assign sram_req_data = $anyseq;
endmodule

// A snapshot can take arbitrarily many cycles. Its final cycle returns
// the previous SRAM response and needs no additional request.
module lcd_controller
    #(parameter integer CLOCK_HZ = 65000000)
    (input wire clk, reset, gfx_clk, gfx_reset,
     input wire configure, palette_write, present, launch,
     input wire [23 : 0] data,
     output wire idle, palette_ready,
     output wire [31 : 0] frames,
     input wire capture,
     output wire copying,
     output wire [13 : 0] source,
     input wire [31 : 0] source_data,
     input wire source_valid,
     output wire captured,
     output wire lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl);
    (* anyseq *) reg finish;
    reg busy;
    always @(posedge gfx_clk)
        busy <= !gfx_reset && (capture || copying);
    assign copying = busy && !finish;
    assign captured = !gfx_reset && busy && finish;
    assign idle = $anyseq;
    assign palette_ready = $anyseq;
    assign frames = $anyseq;
    assign source = $anyseq;
    assign {lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl} = 0;
endmodule

// Abstract the scanout endpoints independently of the graphics bridge.
// Capture can take any positive number of cycles, including after reset.
module frame_capture
    (input wire clk, reset, gfx_clk, gfx_reset,
     input wire palette_write, present,
     input wire [23 : 0] data,
     output wire palette_ready,
     input wire capture,
     output wire copying,
     output wire [13 : 0] source,
     input wire [31 : 0] source_data,
     input wire source_valid,
     output wire captured,
     input wire read,
     input wire [13 : 0] word_address,
     output wire [31 : 0] word,
     input wire [7 : 0] index,
     output wire [15 : 0] pixel);
    (* anyseq *) reg finish;
    reg busy;
    always @(posedge gfx_clk)
        busy <= !gfx_reset && (capture || copying);
    assign copying = busy && !finish;
    assign captured = !gfx_reset && busy && finish;
    assign palette_ready = $anyseq;
    assign source = $anyseq;
    assign word = $anyseq;
    assign pixel = $anyseq;
endmodule

module indexed_scanout
    #(parameter integer CLOCK_HZ = 0)
    (input wire clk, reset, launch, configure,
     input wire [23 : 0] data,
     output wire idle,
     output wire [31 : 0] frames,
     output wire read, palette_read,
     output wire [13 : 0] word_address,
     input wire [31 : 0] word,
     output wire [7 : 0] index,
     input wire [15 : 0] pixel,
     input wire space,
     output wire put, commit,
     output wire [8 : 0] address,
     output wire [31 : 0] payload,
     output wire [10 : 0] length);
    assign idle = $anyseq;
    assign frames = $anyseq;
    assign {read, palette_read, word_address, index} = 0;
    assign {put, commit, address, payload, length} = 0;
endmodule

module lcd_scanout
    #(parameter integer CLOCK_HZ = 65000000)
    (input wire clk, reset, launch, blank, grant,
     input wire [1 : 0] mode, speed,
     output wire busy, read,
     output wire [13 : 0] word_address,
     input wire [31 : 0] word,
     output wire [7 : 0] index,
     input wire [15 : 0] pixel,
     output wire lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl);
    assign busy = $anyseq;
    assign lcd_bl = $anyseq;
    assign {read, word_address, index} = 0;
    assign {lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n} = 0;
endmodule
