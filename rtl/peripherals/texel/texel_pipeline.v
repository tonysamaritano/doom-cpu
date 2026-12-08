`include "texel_pipeline_regs.vh"

// Queued SRAM-to-SRAM texture mapper. The MMIO adapter owns command admission;
// the sequencer issues one memory operation at a time.
module texel_pipeline
    #(parameter [31 : 0] SRAM_BASE = 32'h10000000, SRAM_MASK = 32'hfff80000,
      parameter [31 : 0] STRIDE = `TEXEL_PIPELINE_STRIDE,
      parameter integer SPAN_TILE_BITS = `TEXEL_PIPELINE_SPAN_TILE_BITS,
      parameter integer COLUMN_WRAP_BITS = `TEXEL_PIPELINE_COLUMN_WRAP_BITS,
      parameter integer COMBINE_SPANS = 1)
    (input wire clk, reset,
     input wire mmio_req_valid, mmio_req_write,
     input wire [4 : 0] mmio_req_addr,
     input wire [3 : 0] mmio_req_mask,
     input wire [31 : 0] mmio_req_data,
     output wire mmio_req_ready, mmio_req_can_fault, mmio_rsp_valid,
     output reg mmio_rsp_fault,
     output reg [31 : 0] mmio_rsp_data,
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
    localparam [2 : 0] IDLE = 3'd0, TEXEL_REQUEST = 3'd1, TEXEL_RESPONSE = 3'd2,
                       MAP_REQUEST = 3'd3, MAP_RESPONSE = 3'd4,
                       PIXEL_WRITE = 3'd5;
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

    reg [2 : 0] state;
    reg active_combine, column;
    reg [31 : 0] dest, count, position, step, source;
    reg [31 : 8] cmap_base;
    reg [7 : 0] texel;

    wire full = queue_level == QUEUE_DEPTH;
    wire busy = state != IDLE || queue_level != 0;
`ifdef VERILATOR
    assign sim_busy = busy;
`endif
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
    wire field_write =
             mmio_req_write && (mmio_req_addr == `TEXEL_PIPELINE_REG_DEST ||
                                mmio_req_addr == `TEXEL_PIPELINE_REG_COUNT ||
                                mmio_req_addr == `TEXEL_PIPELINE_REG_POS ||
                                mmio_req_addr == `TEXEL_PIPELINE_REG_STEP ||
                                mmio_req_addr == `TEXEL_PIPELINE_REG_SOURCE);
    wire word_access = (&mmio_req_mask);
    assign mmio_req_can_fault =
               !(word_access && (status_selected || field_write || go));
    assign mmio_req_ready = !reset && !(word_access && go && full);
    wire mmio_accept = mmio_req_valid && mmio_req_ready;
    assign mmio_rsp_valid = !reset && mmio_pending;

    // The widened destination accommodates 0xffffffff * (MAX_DEST_STEP + 1),
    // so neither the count product nor the endpoint can wrap before validation.
    wire [DEST_END_BITS - 1 : 0] span_dest_delta = {{DEST_HIGH_BITS{1'b0}},
                                                    shadow_count};
    wire [DEST_END_BITS - 1 : 0] column_dest_delta = span_dest_delta * STRIDE;
    wire [DEST_END_BITS - 1 : 0] shadow_dest_last = {{DEST_HIGH_BITS{1'b0}},
                                                     shadow_dest} +
                                                    (column_go
                                                         ? column_dest_delta
                                                         : span_dest_delta);
    wire [31 : 0] source_last_offset =
                      column_go ? COLUMN_SOURCE_LAST : SPAN_SOURCE_LAST;
    wire [32 : 0] shadow_source_last = {1'b0, shadow_source} +
                                       {1'b0, source_last_offset};
    wire [31 : 0] cmap_last = {mmio_req_data[31 : 8], 8'hff};
    wire dest_in_sram = shadow_dest >= SRAM_BASE &&
                        shadow_dest_last <= {{DEST_HIGH_BITS{1'b0}}, SRAM_LAST};
    wire source_in_sram = shadow_source >= SRAM_BASE &&
                          shadow_source_last <= {1'b0, SRAM_LAST};
    wire cmap_in_sram = mmio_req_data >= SRAM_BASE && cmap_last <= SRAM_LAST;
    wire cmap_aligned = mmio_req_data[7 : 0] == 0;
    wire dest_overlaps_cmap =
             shadow_dest <= cmap_last &&
             shadow_dest_last >= {{DEST_HIGH_BITS{1'b0}}, mmio_req_data};
    wire command_valid = dest_in_sram && source_in_sram && cmap_in_sram &&
                         cmap_aligned && !dest_overlaps_cmap;

    // A span may read pixels it wrote earlier. Preserve the original write
    // ordering when any of its destination bytes can alias its source.
    wire span_can_combine =
             COMBINE_SPANS != 0 && !column_go &&
             (shadow_dest_last < {{DEST_HIGH_BITS{1'b0}}, shadow_source} ||
              shadow_source_last < {1'b0, shadow_dest});

    wire enqueue = mmio_accept && word_access && go && command_valid;
    wire dequeue = !reset && state == IDLE && queue_level != 0;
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
                            if (!command_valid)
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
                queue[queue_write] <= {span_can_combine, column_go,
                                       shadow_dest,      shadow_count,
                                       shadow_pos,       shadow_step,
                                       shadow_source,    mmio_req_data[31 : 8]};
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
    wire map_lookup_ready, map_lookup_rsp_valid, map_read_valid;
    wire [7 : 0] map_lookup_rsp_data;
    wire [31 : 2] map_read_address;
    wire pixel_write = state == PIXEL_WRITE;
    wire mapped_pixel = state == MAP_RESPONSE && map_lookup_rsp_valid;
    wire combine_span = COMBINE_SPANS != 0 && active_combine;
    wire continue_buffering =
             mapped_pixel && combine_span && count != 0 && dest[1 : 0] != 2'd3;
    wire [3 : 0] pixel_mask = 4'b0001 << dest[1 : 0];
    wire [4 : 0] pixel_shift = {dest[1 : 0], 3'b000};
    wire [31 : 0] write_data;
    wire [3 : 0] write_mask;
    assign sram_req_valid = !reset && (state == TEXEL_REQUEST ||
                                       map_read_valid || pixel_write);
    assign sram_req_write = pixel_write;
    assign sram_req_addr = pixel_write      ? {dest[31 : 2], 2'b00}
                           : map_read_valid ? {map_read_address, 2'b00}
                                            : {texel_addr[31 : 2], 2'b00};
    assign sram_req_mask = pixel_write ? write_mask : 4'hf;
    assign sram_req_data = pixel_write ? write_data : 32'b0;
    wire pixel_written = sram_req_valid && sram_req_write && sram_req_ready;
    wire advance_pixel = continue_buffering || (pixel_written && count != 0);

    generate
        if (COMBINE_SPANS != 0)
        begin : with_combining
            reg [31 : 0] word_data;
            reg [3 : 0] word_mask;
            assign write_data = word_data;
            assign write_mask = word_mask;
            // A word holds at most one pixel per lane. After the last pixel
            // in the group, dest still names this word until SRAM accepts it.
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
                                   .lookup_valid(state == MAP_REQUEST),
                                   .lookup_ready(map_lookup_ready),
                                   .lookup_base(cmap_base),
                                   .lookup_index(texel),
                                   .lookup_rsp_valid(map_lookup_rsp_valid),
                                   .lookup_rsp_data(map_lookup_rsp_data),
                                   .read_valid(map_read_valid),
                                   .read_ready(sram_req_ready),
                                   .read_address(map_read_address),
                                   .read_rsp_valid(sram_rsp_valid &&
                                                   state == MAP_RESPONSE),
                                   .read_rsp_data(sram_rsp_data),
                                   .snoop_valid(sram_snoop_valid),
                                   .snoop_base(sram_snoop_base),
                                   .snoop_mask(sram_snoop_mask));

    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            active_combine <= 0;
            column <= 0;
            dest <= 0;
            count <= 0;
            position <= 0;
            step <= 0;
            source <= 0;
            cmap_base <= 0;
            texel <= 0;
        end
        else
        begin
            if (advance_pixel)
            begin
                dest <= dest + dest_step;
                count <= count - 1'b1;
                position <= position + step;
            end
            case (state)
                IDLE:
                    if (dequeue)
                    begin
                        {active_combine, column, dest,   count,
                         position,       step,   source, cmap_base} <=
                            queue[queue_read];
                        state <= TEXEL_REQUEST;
                    end
                TEXEL_REQUEST:
                    if (sram_req_ready)
                        state <= TEXEL_RESPONSE;
                TEXEL_RESPONSE:
                    if (sram_rsp_valid)
                    begin
                        texel <= sram_rsp_data[8 * texel_addr[1 : 0] +: 8];
                        state <= MAP_REQUEST;
                    end
                MAP_REQUEST:
                    if (map_lookup_ready)
                        state <= MAP_RESPONSE;
                MAP_RESPONSE:
                    if (map_lookup_rsp_valid)
                        state <=
                            continue_buffering ? TEXEL_REQUEST : PIXEL_WRITE;
                PIXEL_WRITE:
                    if (pixel_written)
                        state <= count == 0 ? IDLE : TEXEL_REQUEST;
                default /* Defensive recovery for invalid state encoding. */:
                    state <= IDLE;
            endcase
        end
    end

`ifdef TEXEL_PIPELINE_FORMAL
`include "texel_pipeline_properties.svh"
`endif
endmodule
