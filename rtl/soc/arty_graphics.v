// Synchronous memory and TP1 share a graphics clock. One ordered mailbox
// carries both register operations and uncached graphics accesses. No CPU
// grant, write snoop or SRAM response crosses the clock boundary directly.
module arty_graphics
    #(parameter integer ENABLE_TP1 = 1,
      parameter [31 : 0] GRAPHICS_BASE = 32'h10040000,
                         GRAPHICS_MASK = 32'hfffc0000)
    (input wire clk, reset, gfx_clk, gfx_reset,
     input wire req_valid, req_write, req_control,
     input wire [31 : 0] req_addr, req_data,
     input wire [3 : 0] req_mask,
     output wire req_ready, rsp_valid,
     output reg rsp_fault,
     output reg [31 : 0] rsp_data
`ifdef VERILATOR
     ,
     output wire sim_draw
`endif
    );

    // Change the token once per transfer. The sender holds all payload bits
    // through the return acknowledgement. Both domains reset to token zero.
    reg offered, pending;
    reg [69 : 0] command;
    reg completed;
    reg [32 : 0] reply;
    (* async_reg = "true" *) reg [1 : 0] reply_sync, command_sync;
    reg returning;
    assign req_ready = !reset && !pending;
    assign rsp_valid = !reset && returning;
    always @(posedge clk)
    begin
        if (reset)
        begin
            offered <= 0;
            pending <= 0;
            reply_sync <= 0;
            returning <= 0;
        end
        else
        begin
            reply_sync <= {reply_sync[0], completed};
            returning <= pending && reply_sync[1] == offered;
            if (pending && reply_sync[1] == offered)
            begin
                pending <= 0;
                {rsp_fault, rsp_data} <= reply;
            end
            if (req_valid && req_ready)
            begin
                command <=
                    {req_control, req_write, req_addr, req_mask, req_data};
                pending <= 1;
                offered <= !offered;
            end
        end
    end

    reg active, issued, control, write;
    reg [31 : 0] address, data;
    reg [3 : 0] mask;
    wire io_ready, io_response, io_fault;
    wire [31 : 0] io_data;
    wire cpu_ready, cpu_response;
    wire [31 : 0] memory_data;
    wire offer = active && !issued;
    always @(posedge gfx_clk)
    begin
        if (gfx_reset)
        begin
            command_sync <= 0;
            completed <= 0;
            active <= 0;
            issued <= 0;
        end
        else
        begin
            command_sync <= {command_sync[0], offered};
            if (!active && command_sync[1] != completed)
            begin
                {control, write, address, mask, data} <= command;
                active <= 1;
            end
            if (offer && (control ? io_ready : cpu_ready))
                issued <= 1;
            if (issued && (control ? io_response : cpu_response))
            begin
                reply <= control ? {io_fault, io_data} : {1'b0, memory_data};
                completed <= command_sync[1];
                active <= 0;
                issued <= 0;
            end
        end
    end

    wire tp_valid, tp_ready, tp_write, tp_response;
    wire [31 : 0] tp_addr, tp_data;
    wire [3 : 0] tp_mask;
    wire ram_valid, ram_write, ram_response;
    wire [31 : 0] ram_addr, ram_data, ram_result;
    wire unused_byte_offset = |ram_addr[1 : 0];
    wire [3 : 0] ram_mask;
    generate
        if (ENABLE_TP1 != 0)
        begin : with_tp1
            wire unused_can_fault;
`ifdef VERILATOR
            wire unused_busy, unused_pixel_busy, unused_setup_busy;
`endif
            texel_pipeline_v1 #(.SRAM_BASE(GRAPHICS_BASE),
                                .SRAM_MASK(GRAPHICS_MASK))
                tp1(.clk(gfx_clk),
                    .reset(gfx_reset),
                    .mmio_req_valid(offer && control),
                    .mmio_req_ready(io_ready),
                    .mmio_req_can_fault(unused_can_fault),
                    .mmio_req_write(write),
                    .mmio_req_addr(address[5 : 0]),
                    .mmio_req_mask(mask),
                    .mmio_req_data(data),
                    .mmio_rsp_valid(io_response),
                    .mmio_rsp_data(io_data),
                    .mmio_rsp_fault(io_fault),
                    .sram_req_valid(tp_valid),
                    .sram_req_ready(tp_ready),
                    .sram_req_write(tp_write),
                    .sram_req_addr(tp_addr),
                    .sram_req_mask(tp_mask),
                    .sram_req_data(tp_data),
                    .sram_rsp_valid(tp_response),
                    .sram_rsp_data(memory_data),
`ifdef VERILATOR
                    .sim_busy(unused_busy),
                    .sim_pixel_busy(unused_pixel_busy),
                    .sim_setup_busy(unused_setup_busy),
`endif
                    .sram_snoop_valid(ram_valid && ram_write),
                    .sram_snoop_base(ram_addr[31 : 8]),
                    .sram_snoop_mask(ram_mask));
        end
        else
        begin : no_tp1
            assign io_ready = 0;
            assign io_response = 0;
            assign io_fault = 0;
            assign io_data = 0;
            assign tp_valid = 0;
            assign tp_write = 0;
            assign tp_addr = 0;
            assign tp_mask = 0;
            assign tp_data = 0;
        end
    endgenerate
`ifdef VERILATOR
    assign sim_draw = tp_valid && tp_ready && tp_write;
`endif
    sram_arbiter #(.REQUESTERS(2))
        arbiter(.clk(gfx_clk),
                .reset(gfx_reset),
                .req_valid({tp_valid, offer && !control}),
                .req_write({tp_write, write}),
                .req_addr({tp_addr, address}),
                .req_data({tp_data, data}),
                .req_mask({tp_mask, mask}),
                .req_ready({tp_ready, cpu_ready}),
                .rsp_valid({tp_response, cpu_response}),
                .rsp_data(memory_data),
                .ram_req_valid(ram_valid),
                .ram_req_write(ram_write),
                .ram_req_addr(ram_addr),
                .ram_req_data(ram_data),
                .ram_req_mask(ram_mask),
                .ram_rsp_valid(ram_response),
                .ram_rsp_data(ram_result));
    localparam integer WORDS = ((~GRAPHICS_MASK) >> 2) + 1;
    sram #(.WORDS(WORDS))
        ram(.clk(gfx_clk),
            .reset(gfx_reset),
            .req_valid(ram_valid),
            .req_write(ram_write),
            .word_address(ram_addr[$clog2(WORDS) + 1 : 2]),
            .req_mask(ram_mask),
            .req_data(ram_data),
            .rsp_valid(ram_response),
            .rsp_data(ram_result));
endmodule
