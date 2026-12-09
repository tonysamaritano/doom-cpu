`include "texel_pipeline_regs.vh"

// Queued SRAM-to-SRAM texture mapper. Texel issue, colormap lookup and pixel
// output overlap. The pixel write and both read paths share one SRAM port.
module texel_pipeline
    #(parameter [31 : 0] SRAM_BASE = 32'h10000000, SRAM_MASK = 32'hfff80000,
      parameter [31 : 0] STRIDE = `TEXEL_PIPELINE_STRIDE,
      parameter integer SPAN_TILE_BITS = `TEXEL_PIPELINE_SPAN_TILE_BITS,
      parameter integer COLUMN_WRAP_BITS = `TEXEL_PIPELINE_COLUMN_WRAP_BITS,
      parameter integer COMBINE_SPANS = 1,
      parameter integer DIRECT_COMMANDS = 0)
    (input wire clk, reset,
     input wire mmio_req_valid, mmio_req_write,
     input wire [4 : 0] mmio_req_addr,
     input wire [3 : 0] mmio_req_mask,
     input wire [31 : 0] mmio_req_data,
     output wire mmio_req_ready, mmio_req_can_fault, mmio_rsp_valid,
     output reg mmio_rsp_fault,
     output reg [31 : 0] mmio_rsp_data,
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
`ifdef VERILATOR
     output wire sim_busy,
`endif
     input wire [3 : 0] sram_snoop_mask);
    localparam [1 : 0] SRAM_NONE = 2'd0, SRAM_TEXEL = 2'd1, SRAM_REFILL = 2'd2,
                       SRAM_WRITE = 2'd3;
    localparam [3 : 0] QUEUE_DEPTH = 4'd8;
    localparam integer COMMAND_BITS = 2 + 5 * 32 + 24;
    localparam [31 : 0] MAX_DEST_STEP = STRIDE > 1 ? STRIDE : 32'd1;
    localparam integer DEST_HIGH_BITS = $clog2({1'b0, MAX_DEST_STEP} + 33'd1);
    localparam integer DEST_END_BITS = 32 + DEST_HIGH_BITS;
    localparam [31 : 0] SRAM_LAST = SRAM_BASE | ~SRAM_MASK;
    localparam [31 : 0] SPAN_SOURCE_LAST =
                            32'hffffffff >> (32 - 2 * SPAN_TILE_BITS);
    localparam [31 : 0] COLUMN_SOURCE_LAST =
                            32'hffffffff >> (32 - COLUMN_WRAP_BITS);

    reg [31 : 0] shadow_dest, shadow_count, shadow_pos, shadow_step,
                 shadow_source;
    reg sticky_error, mmio_pending;
    reg [COMMAND_BITS - 1 : 0] queue[0 : QUEUE_DEPTH - 1];
    reg [2 : 0] queue_read, queue_write;
    reg [3 : 0] queue_level;

    reg active, active_overlap_safe, column;
    reg issue_done, serial_pixel_live;
    reg [31 : 0] count, position, step, source;
    reg [31 : 8] cmap_base;
    reg write_pending;
    reg [31 : 0] write_dest, write_count;

    wire full = queue_level == QUEUE_DEPTH;
    wire busy = active || queue_level != 0;
`ifdef VERILATOR
    assign sim_busy = busy;
`endif
    assign command_busy = busy;
    assign command_queue_level = queue_level;
    assign command_ready = DIRECT_COMMANDS != 0 && !reset && !full;
    wire direct_accept = command_valid && command_ready;
    wire [31 : 0] go_dest = DIRECT_COMMANDS != 0 ? command_dest : shadow_dest;
    wire [31 : 0] go_count =
                      DIRECT_COMMANDS != 0 ? command_count : shadow_count;
    wire [31 : 0] go_pos = DIRECT_COMMANDS != 0 ? command_pos : shadow_pos;
    wire [31 : 0] go_step = DIRECT_COMMANDS != 0 ? command_step : shadow_step;
    wire [31 : 0] go_source =
                      DIRECT_COMMANDS != 0 ? command_source : shadow_source;
    wire [31 : 0] go_cmap = DIRECT_COMMANDS != 0 ? command_cmap : mmio_req_data;
    wire [31 : 0] status =
                      (busy ? `TEXEL_PIPELINE_STATUS_BUSY : 32'b0) |
                      ({28'b0, queue_level}
                       << `TEXEL_PIPELINE_STATUS_QUEUE_LEVEL_SHIFT) |
                      (sticky_error ? `TEXEL_PIPELINE_STATUS_ERROR : 32'b0);

    wire status_selected = mmio_req_addr == `TEXEL_PIPELINE_REG_STATUS;
    wire span_go =
             mmio_req_write && mmio_req_addr == `TEXEL_PIPELINE_REG_SPAN_GO;
    wire column_go =
             mmio_req_write && mmio_req_addr == `TEXEL_PIPELINE_REG_COLUMN_GO;
    wire go = span_go || column_go;
    wire go_column = DIRECT_COMMANDS != 0 ? command_column : column_go;
    wire field_write =
             mmio_req_write && (mmio_req_addr == `TEXEL_PIPELINE_REG_DEST ||
                                mmio_req_addr == `TEXEL_PIPELINE_REG_COUNT ||
                                mmio_req_addr == `TEXEL_PIPELINE_REG_POS ||
                                mmio_req_addr == `TEXEL_PIPELINE_REG_STEP ||
                                mmio_req_addr == `TEXEL_PIPELINE_REG_SOURCE);
    wire word_access = (&mmio_req_mask);
    assign mmio_req_can_fault =
               !(word_access && (status_selected || field_write || go));
    assign mmio_req_ready =
               DIRECT_COMMANDS == 0 && !reset && !(word_access && go && full);
    wire mmio_accept = mmio_req_valid && mmio_req_ready;
    assign mmio_rsp_valid = !reset && mmio_pending;

    // The widened destination accommodates 0xffffffff * (MAX_DEST_STEP + 1),
    // so neither the count product nor the endpoint can wrap before validation.
    wire [DEST_END_BITS - 1 : 0] span_dest_delta = {{DEST_HIGH_BITS{1'b0}},
                                                    go_count};
    wire [DEST_END_BITS - 1 : 0] column_dest_delta = span_dest_delta * STRIDE;
    wire [DEST_END_BITS - 1 : 0] shadow_dest_last = {{DEST_HIGH_BITS{1'b0}},
                                                     go_dest} +
                                                    (go_column
                                                         ? column_dest_delta
                                                         : span_dest_delta);
    wire [31 : 0] source_last_offset =
                      go_column ? COLUMN_SOURCE_LAST : SPAN_SOURCE_LAST;
    wire [32 : 0] shadow_source_last = {1'b0, go_source} +
                                       {1'b0, source_last_offset};
    wire [31 : 0] cmap_last = {go_cmap[31 : 8], 8'hff};
    wire dest_in_sram = go_dest >= SRAM_BASE &&
                        shadow_dest_last <= {{DEST_HIGH_BITS{1'b0}}, SRAM_LAST};
    wire source_in_sram =
             go_source >= SRAM_BASE && shadow_source_last <= {1'b0, SRAM_LAST};
    wire cmap_in_sram = go_cmap >= SRAM_BASE && cmap_last <= SRAM_LAST;
    wire cmap_aligned = go_cmap[7 : 0] == 0;
    wire dest_overlaps_cmap =
             go_dest <= cmap_last &&
             shadow_dest_last >= {{DEST_HIGH_BITS{1'b0}}, go_cmap};
    wire command_legal = dest_in_sram && source_in_sram && cmap_in_sram &&
                         cmap_aligned && !dest_overlaps_cmap;

    // A command may read pixels it wrote earlier. Issue only one pixel at
    // a time when any of its destination bytes can alias its source.
    wire overlap_safe_go =
             shadow_dest_last < {{DEST_HIGH_BITS{1'b0}}, go_source} ||
             shadow_source_last < {1'b0, go_dest};

    assign command_error = direct_accept && !command_legal;
    wire enqueue = (direct_accept || (mmio_accept && word_access && go)) &&
                   command_legal;
    wire dequeue = !reset && !active && queue_level != 0;
    always @(posedge clk)
    begin
        if (reset)
        begin
            shadow_dest <= 0;
            shadow_count <= 0;
            shadow_pos <= 0;
            shadow_step <= 0;
            shadow_source <= 0;
            sticky_error <= 0;
            mmio_pending <= 0;
            mmio_rsp_fault <= 0;
            mmio_rsp_data <= 0;
            queue_read <= 0;
            queue_write <= 0;
            queue_level <= 0;
        end
        else
        begin
            mmio_pending <= mmio_accept;
            mmio_rsp_fault <= mmio_accept && mmio_req_can_fault;
            if (mmio_accept)
            begin
                mmio_rsp_data <=
                    word_access && status_selected && !mmio_req_write ? status
                                                                      : 0;
                if (!mmio_req_can_fault && mmio_req_write)
                begin
                    case (mmio_req_addr)
                        `TEXEL_PIPELINE_REG_DEST:
                            shadow_dest <= mmio_req_data;
                        `TEXEL_PIPELINE_REG_COUNT:
                            shadow_count <= mmio_req_data;
                        `TEXEL_PIPELINE_REG_POS:
                            shadow_pos <= mmio_req_data;
                        `TEXEL_PIPELINE_REG_STEP:
                            shadow_step <= mmio_req_data;
                        `TEXEL_PIPELINE_REG_SOURCE:
                            shadow_source <= mmio_req_data;
                        `TEXEL_PIPELINE_REG_SPAN_GO,
                            `TEXEL_PIPELINE_REG_COLUMN_GO:
                            if (!command_legal)
                                sticky_error <= 1;
                        `TEXEL_PIPELINE_REG_STATUS:
                            if (|(mmio_req_data & `TEXEL_PIPELINE_STATUS_ERROR))
                                sticky_error <= 0;
                        default /* Guarded by legal MMIO write decode. */:
                            ;
                    endcase
                end
            end
            // Capacity comes from the pre-edge queue level. Dequeue can make
            // a full FIFO ready on the following cycle.
            if (enqueue)
            begin
                queue[queue_write] <=
                    {overlap_safe_go, go_column, go_dest,   go_count,
                     go_pos,          go_step,   go_source, go_cmap[31 : 8]};
                queue_write <= queue_write + 1'b1;
            end
            if (dequeue)
                queue_read <= queue_read + 1'b1;
            case ({enqueue, dequeue})
                2'b10:
                    queue_level <= queue_level + 1'b1;
                2'b01:
                    queue_level <= queue_level - 1'b1;
                default:
                    ;
            endcase
        end
    end

    wire [31 : 0] span_spot = {{(32 - 2 * SPAN_TILE_BITS){1'b0}},
                               position[15 -: SPAN_TILE_BITS],
                               position[31 -: SPAN_TILE_BITS]};
    wire [31 : 0] column_spot = {{(32 - COLUMN_WRAP_BITS){1'b0}},
                                 position[16 +: COLUMN_WRAP_BITS]};
    wire [31 : 0] spot = column ? column_spot : span_spot;
    wire [31 : 0] texel_addr = source + spot;
    wire [31 : 0] dest_step = column ? STRIDE : 32'd1;
    wire map_lookup_ready, map_lookup_rsp_valid, map_read_valid, refill_active;
    wire [7 : 0] map_lookup_rsp_data;
    wire [31 : 2] map_read_address;

    // The fixed SRAM reply can bypass the spill when the cache can accept
    // it. A miss or a pending write can block that lookup and retain a byte.
    reg [1 : 0] reply_owner, held_request;
    reg [1 : 0] reply_lane;
    reg texel_spill_valid;
    reg [7 : 0] texel_spill;
    wire texel_returned = reply_owner == SRAM_TEXEL;
    wire [7 : 0] returned_texel = sram_rsp_data[8 * reply_lane +: 8];
    wire map_lookup_valid = texel_spill_valid || texel_returned;
    wire [7 : 0] map_lookup_index =
                     texel_spill_valid ? texel_spill : returned_texel;
    wire map_lookup_accepted = map_lookup_valid && map_lookup_ready;
    wire texel_pop = texel_spill_valid && map_lookup_accepted;
    wire texel_push = texel_returned && !map_lookup_accepted;
    wire texel_offer = active && !issue_done && !refill_active &&
                       (active_overlap_safe || !serial_pixel_live);

    // A held offer keeps the port until accepted. A fresh texel offer follows
    // both writes and refills, so the cache is ready and a retained texel can
    // transfer before the newly offered read returns.
    wire [1 : 0] request_owner = held_request != SRAM_NONE ? held_request
                                 : write_pending           ? SRAM_WRITE
                                 : map_read_valid          ? SRAM_REFILL
                                 : texel_offer             ? SRAM_TEXEL
                                                           : SRAM_NONE;
    wire pixel_write = request_owner == SRAM_WRITE;
    assign sram_req_valid = !reset && request_owner != SRAM_NONE;
    assign sram_req_write = pixel_write;
    assign sram_req_addr = pixel_write ? {write_dest[31 : 2], 2'b00}
                           : request_owner == SRAM_REFILL
                               ? {map_read_address, 2'b00}
                               : {texel_addr[31 : 2], 2'b00};
    wire sram_accepted = sram_req_valid && sram_req_ready;
    wire texel_accepted = sram_accepted && request_owner == SRAM_TEXEL;
    wire refill_accepted = sram_accepted && request_owner == SRAM_REFILL;
    wire pixel_written = sram_accepted && pixel_write;

    wire map_lookup_rsp_ready = !reset && !write_pending;
    wire mapped_pixel = map_lookup_rsp_valid && map_lookup_rsp_ready;
    wire combine_span = COMBINE_SPANS != 0 && active_overlap_safe && !column;
    wire continue_buffering = mapped_pixel && combine_span &&
                              write_count != 0 && write_dest[1 : 0] != 2'd3;
    wire advance_pixel =
             continue_buffering || (pixel_written && write_count != 0);
    wire command_finished = pixel_written && write_count == 0;
    wire [3 : 0] pixel_mask = 4'b0001 << write_dest[1 : 0];
    wire [4 : 0] pixel_shift = {write_dest[1 : 0], 3'b000};
    wire [31 : 0] write_data;
    wire [3 : 0] write_mask;
    assign sram_req_mask = pixel_write ? write_mask : 4'hf;
    assign sram_req_data = pixel_write ? write_data : 32'b0;

    generate
        if (COMBINE_SPANS != 0)
        begin : with_combining
            reg [31 : 0] word_data;
            reg [3 : 0] word_mask;
            assign write_data = word_data;
            assign write_mask = word_mask;
            // A word holds at most one pixel per lane. After the last pixel
            // in the group, write_dest names the word until SRAM accepts it.
            always @(posedge clk)
            begin
                if (reset || pixel_written)
                begin
                    word_data <= 0;
                    word_mask <= 0;
                end
                else if (mapped_pixel)
                begin
                    word_data <= word_data |
                                 ({24'b0, map_lookup_rsp_data} << pixel_shift);
                    word_mask <= word_mask | pixel_mask;
                end
            end
        end
        else
        begin : without_combining
            reg [7 : 0] pixel;
            assign write_data = {24'b0, pixel} << pixel_shift;
            assign write_mask = pixel_mask;
            always @(posedge clk)
            begin
                if (reset)
                    pixel <= 0;
                else if (mapped_pixel)
                    pixel <= map_lookup_rsp_data;
            end
        end
    endgenerate

    texel_colormap_cache colormaps(.clk(clk),
                                   .reset(reset),
                                   .lookup_valid(map_lookup_valid),
                                   .lookup_ready(map_lookup_ready),
                                   .lookup_base(cmap_base),
                                   .lookup_index(map_lookup_index),
                                   .lookup_rsp_valid(map_lookup_rsp_valid),
                                   .lookup_rsp_ready(map_lookup_rsp_ready),
                                   .lookup_rsp_data(map_lookup_rsp_data),
                                   .refill_active(refill_active),
                                   .read_valid(map_read_valid),
                                   .read_ready(refill_accepted),
                                   .read_address(map_read_address),
                                   .read_rsp_valid(sram_rsp_valid &&
                                                   reply_owner == SRAM_REFILL),
                                   .read_rsp_data(sram_rsp_data),
                                   .snoop_valid(sram_snoop_valid),
                                   .snoop_base(sram_snoop_base),
                                   .snoop_mask(sram_snoop_mask));

    always @(posedge clk)
    begin
        if (reset)
        begin
            held_request <= SRAM_NONE;
            reply_owner <= SRAM_NONE;
            reply_lane <= 0;
            texel_spill_valid <= 0;
            texel_spill <= 0;
        end
        else
        begin
            held_request <=
                sram_req_valid && !sram_req_ready ? request_owner : SRAM_NONE;
            // The SRAM supplies this read's response on the following edge.
            reply_owner <=
                sram_accepted && !pixel_write ? request_owner : SRAM_NONE;
            if (texel_accepted)
                reply_lane <= texel_addr[1 : 0];
            if (texel_push || texel_pop)
                texel_spill_valid <= texel_push;
            if (texel_push)
                texel_spill <= returned_texel;
        end
    end

    always @(posedge clk)
    begin
        if (reset)
        begin
            active <= 0;
            active_overlap_safe <= 0;
            column <= 0;
            issue_done <= 0;
            serial_pixel_live <= 0;
            count <= 0;
            position <= 0;
            step <= 0;
            source <= 0;
            cmap_base <= 0;
            write_dest <= 0;
            write_count <= 0;
            write_pending <= 0;
        end
        else if (dequeue)
        begin
            active <= 1;
            issue_done <= 0;
            {active_overlap_safe,
             column,
             write_dest,
             count,
             position,
             step,
             source,
             cmap_base} <= queue[queue_read];
            write_count <= queue[queue_read][151 : 120];
        end
        else
        begin
            if (texel_accepted)
            begin
                serial_pixel_live <= 1;
                if (count == 0)
                    issue_done <= 1;
                else
                begin
                    count <= count - 1'b1;
                    position <= position + step;
                end
            end
            if (mapped_pixel && !continue_buffering)
                write_pending <= 1;
            if (pixel_written)
            begin
                serial_pixel_live <= 0;
                write_pending <= 0;
            end
            if (advance_pixel)
            begin
                write_dest <= write_dest + dest_step;
                write_count <= write_count - 1'b1;
            end
            if (command_finished)
                active <= 0;
        end
    end

`ifdef TEXEL_PIPELINE_FORMAL
`include "texel_pipeline_properties.svh"
`endif
endmodule
