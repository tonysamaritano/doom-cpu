// Pixel endpoint contract proved separately on the direct-command elaboration.
// Every response other than a retained SRAM offer may vary independently.
module texel_pipeline
    #(parameter [31 : 0] SRAM_BASE = 32'h10000000, SRAM_MASK = 32'hfff80000,
      parameter [31 : 0] STRIDE = 320,
      parameter integer SPAN_TILE_BITS = 6, COLUMN_WRAP_BITS = 7,
      parameter integer COMBINE_SPANS = 1, DIRECT_COMMANDS = 0)
    (input wire clk, reset,
     input wire mmio_req_valid, mmio_req_write,
     input wire [4 : 0] mmio_req_addr,
     input wire [3 : 0] mmio_req_mask,
     input wire [31 : 0] mmio_req_data,
     output wire mmio_req_ready, mmio_req_can_fault, mmio_rsp_valid,
     output wire mmio_rsp_fault,
     output wire [31 : 0] mmio_rsp_data,
     input wire command_valid, command_column,
     input wire [31 : 0] command_dest, command_count, command_pos, command_step,
                         command_source, command_cmap,
     output wire command_ready, command_error, command_busy,
     output wire [3 : 0] command_queue_level,
     output wire sram_req_valid, sram_req_write,
     output wire [31 : 0] sram_req_addr, sram_req_data,
     output wire [3 : 0] sram_req_mask,
     input wire sram_req_ready, sram_rsp_valid,
     input wire [31 : 0] sram_rsp_data,
     input wire sram_snoop_valid,
     input wire [31 : 8] sram_snoop_base,
     input wire [3 : 0] sram_snoop_mask);

    (* anyseq *) reg new_request, new_write, new_busy, new_error;
    (* anyseq *) reg [31 : 0] new_address, new_data;
    (* anyseq *) reg [3 : 0] new_mask, new_level;
    reg was_reset, held;
    reg [68 : 0] retained;

    assign command_queue_level =
               was_reset ? 4'd0 : (new_level > 8 ? 4'd8 : new_level);
    assign command_ready = !reset && command_queue_level < 8;
    assign command_error = command_valid && command_ready && new_error;
    assign command_busy = !was_reset && (new_busy || sram_req_valid ||
                                         command_queue_level != 0);

    wire [31 : 0] usable_addr = new_address & (~SRAM_MASK | SRAM_BASE) & ~32'd3;
    assign sram_req_valid = !reset && !was_reset && (held || new_request);
    assign {sram_req_write, sram_req_addr, sram_req_mask, sram_req_data} =
        held ? retained : {new_write, usable_addr, new_mask, new_data};

    always @(posedge clk)
    begin
        was_reset <= reset;
        held <= sram_req_valid && !sram_req_ready;
        if (sram_req_valid && !sram_req_ready)
            retained <=
                {sram_req_write, sram_req_addr, sram_req_mask, sram_req_data};
    end

    assign mmio_req_ready = 0;
    assign mmio_req_can_fault = 1;
    assign mmio_rsp_valid = 0;
    assign mmio_rsp_fault = 0;
    assign mmio_rsp_data = 0;
endmodule
