`include "texel_pipeline_v1_regs.vh"

// TP1 orders legacy draws, walls and planes before the shared pixel engine.
module texel_pipeline_v1
    #(parameter [31 : 0] SRAM_BASE = 32'h10000000, SRAM_MASK = 32'hfff80000)
    (input wire clk, reset,
     input wire mmio_req_valid, mmio_req_write,
     input wire [5 : 0] mmio_req_addr,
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
     input wire [3 : 0] sram_snoop_mask
`ifdef VERILATOR
     ,
     output wire sim_busy, sim_pixel_busy, sim_setup_busy
`endif
    );

    localparam [2 : 0] OP_SPAN = 0, OP_COLUMN = 1, OP_PLANE = 2, OP_WALL = 3,
                       OP_CLEAR = 4;
    localparam [31 : 0] SRAM_LAST = SRAM_BASE | ~SRAM_MASK;
    localparam [3 : 0] QUEUE_DEPTH = 8;
    localparam [3 : 0] CONTEXT_WORDS = `TEXEL_PIPELINE_V1_WALL_CONTEXT_WORDS;

    reg [31 : 0] shadow_dest, shadow_count, shadow_pos, shadow_step,
                 shadow_source, shadow_geometry, shadow_scale;
    reg sticky_error, mmio_pending;

    reg [194 : 0] queue[0 : QUEUE_DEPTH - 1];
    reg [2 : 0] queue_read, queue_write;
    reg [3 : 0] queue_level;
    wire [194 : 0] head = queue[queue_read];
    wire [2 : 0] head_op = head[194 : 192];
    wire head_legacy = head_op == OP_SPAN || head_op == OP_COLUMN;
    wire full = queue_level == QUEUE_DEPTH;

    reg context_open, context_bank, active_bank, active_wall;
    reg [3 : 0] context_index;
    reg [3 : 0] context_users[0 : 1];
    reg [31 : 0] context_words[0 : 2 * CONTEXT_WORDS - 1];
    wire [351 : 0] wall_context;
    wire context_complete = context_open && context_index == CONTEXT_WORDS;
    wire context_room = context_users[0] == 0 || context_users[1] == 0;
    wire next_context =
             context_users[context_bank] == 0 ? context_bank : !context_bank;

    genvar word_index;
    generate
        for (word_index = 0; word_index < CONTEXT_WORDS;
             word_index = word_index + 1)
        begin : resolve_context
            assign wall_context[32 * word_index +: 32] =
                       active_bank ? context_words[CONTEXT_WORDS + word_index]
                                   : context_words[word_index];
        end
    endgenerate

    wire setup_active, setup_done, setup_error;
    wire setup_pixel_valid, setup_pixel_column;
    wire [31 : 0] setup_pixel_dest, setup_pixel_count, setup_pixel_pos,
                  setup_pixel_step, setup_pixel_source, setup_pixel_cmap;
    wire pixel_ready, pixel_error, pixel_busy;
    wire [3 : 0] pixel_queue_level;
    wire setup_busy = setup_active || queue_level != 0;
    wire busy = setup_busy || pixel_busy;

`ifdef VERILATOR
    assign sim_busy = busy;
    assign sim_pixel_busy = pixel_busy;
    assign sim_setup_busy = setup_busy;
`endif

    wire [4 : 0] waiting = {1'b0, queue_level} + {1'b0, pixel_queue_level};
    wire [3 : 0] status_level = waiting[4] ? 4'hf : waiting[3 : 0];
    wire [31 : 0] status =
                      (busy ? `TEXEL_PIPELINE_V1_STATUS_BUSY : 32'b0) |
                      ({28'b0, status_level}
                       << `TEXEL_PIPELINE_V1_STATUS_QUEUE_LEVEL_SHIFT) |
                      (sticky_error ? `TEXEL_PIPELINE_V1_STATUS_ERROR : 32'b0);

    wire word_access = &mmio_req_mask;
    wire status_selected = mmio_req_addr == `TEXEL_PIPELINE_V1_REG_STATUS;
    wire span_go = mmio_req_addr == `TEXEL_PIPELINE_V1_REG_SPAN_GO;
    wire column_go = mmio_req_addr == `TEXEL_PIPELINE_V1_REG_COLUMN_GO;
    wire legacy_go = span_go || column_go;
    wire plane_go = mmio_req_addr == `TEXEL_PIPELINE_V1_REG_PLANE_GO;
    wire wall_go = mmio_req_addr == `TEXEL_PIPELINE_V1_REG_WALL_GO;
    wire control = mmio_req_addr == `TEXEL_PIPELINE_V1_REG_CONTROL;
    wire context_begin =
             mmio_req_addr == `TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_BEGIN;
    wire context_data =
             mmio_req_addr == `TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_DATA;
    wire field_write = mmio_req_addr == `TEXEL_PIPELINE_V1_REG_DEST ||
                       mmio_req_addr == `TEXEL_PIPELINE_V1_REG_COUNT ||
                       mmio_req_addr == `TEXEL_PIPELINE_V1_REG_POS ||
                       mmio_req_addr == `TEXEL_PIPELINE_V1_REG_STEP ||
                       mmio_req_addr == `TEXEL_PIPELINE_V1_REG_SOURCE ||
                       mmio_req_addr == `TEXEL_PIPELINE_V1_REG_WALL_GEOMETRY ||
                       mmio_req_addr == `TEXEL_PIPELINE_V1_REG_WALL_SCALE;
    wire submit = legacy_go || plane_go || wall_go || control;
    assign mmio_req_can_fault =
               !(word_access &&
                 (status_selected ||
                  (mmio_req_write &&
                   (submit || field_write || context_begin || context_data))));
    wire bypass_legacy = legacy_go && !setup_busy;
    assign mmio_req_ready =
               !reset && !(word_access && mmio_req_write &&
                           ((submit && (bypass_legacy ? !pixel_ready : full)) ||
                            (context_begin && !context_room)));
    wire mmio_accept = mmio_req_valid && mmio_req_ready;
    wire write_accept = mmio_accept && mmio_req_write && !mmio_req_can_fault;
    assign mmio_rsp_valid = !reset && mmio_pending;

    // Reject bad legacy commands on their GO edge even when older setup work
    // prevents them from reaching the pixel engine immediately.
    wire [40 : 0] legacy_dest_last = {9'b0, shadow_dest} +
                                     (column_go ? {9'b0, shadow_count} * 41'd320
                                                : {9'b0, shadow_count});
    wire [32 : 0] legacy_source_last = {1'b0, shadow_source} +
                                       (column_go ? 33'd127 : 33'd4095);
    wire [31 : 0] legacy_cmap_last = {mmio_req_data[31 : 8], 8'hff};
    wire legacy_legal = shadow_dest >= SRAM_BASE &&
                        legacy_dest_last <= {9'b0, SRAM_LAST} &&
                        shadow_source >= SRAM_BASE &&
                        legacy_source_last <= {1'b0, SRAM_LAST} &&
                        mmio_req_data[7 : 0] == 0 &&
                        mmio_req_data >= SRAM_BASE &&
                        legacy_cmap_last <= SRAM_LAST &&
                        (shadow_dest > legacy_cmap_last ||
                         legacy_dest_last < {9'b0, mmio_req_data});
    wire [32 : 0] plane_descriptor_last = {1'b0, mmio_req_data} + 33'd63;
    wire plane_legal = mmio_req_data[1 : 0] == 0 &&
                       mmio_req_data >= SRAM_BASE &&
                       plane_descriptor_last <= {1'b0, SRAM_LAST};
    wire control_legal =
             mmio_req_data == `TEXEL_PIPELINE_V1_CONTROL_ROW_CACHE_CLEAR;
    wire submit_legal = legacy_go  ? legacy_legal
                        : plane_go ? plane_legal
                        : wall_go  ? context_complete
                                   : control_legal;
    wire enqueue = write_accept && submit && submit_legal && !bypass_legacy;
    wire dequeue = !reset && !setup_active && queue_level != 0 &&
                   (!head_legacy || pixel_ready);
    wire setup_start = dequeue && !head_legacy;
    wire retain_context = enqueue && wall_go;
    wire release_context = setup_done && active_wall;

    genvar bank;
    generate
        for (bank = 0; bank < 2; bank = bank + 1)
        begin : count_context_users
            always @(posedge clk)
            begin
                if (reset)
                    context_users[bank] <= 0;
                else
                begin
                    case ({retain_context && context_bank == bank[0],
                           release_context && active_bank == bank[0]})
                        2'b10:
                            context_users[bank] <= context_users[bank] + 1'b1;
                        2'b01:
                            context_users[bank] <= context_users[bank] - 1'b1;
                        default:
                            ;
                    endcase
                end
            end
        end
    endgenerate

    wire [4 : 0] context_write_index = {1'b0, context_index} +
                                       (context_bank ? {1'b0, CONTEXT_WORDS}
                                                     : 5'd0);
    always @(posedge clk)
    begin
        if (reset)
        begin
            shadow_dest <= 0;
            shadow_count <= 0;
            shadow_pos <= 0;
            shadow_step <= 0;
            shadow_source <= 0;
            shadow_geometry <= 0;
            shadow_scale <= 0;
            sticky_error <= 0;
            mmio_pending <= 0;
            mmio_rsp_fault <= 0;
            mmio_rsp_data <= 0;
            queue_read <= 0;
            queue_write <= 0;
            queue_level <= 0;
            context_open <= 0;
            context_bank <= 0;
            context_index <= 0;
            active_bank <= 0;
            active_wall <= 0;
        end
        else
        begin
            mmio_pending <= mmio_accept;
            mmio_rsp_fault <= mmio_accept && mmio_req_can_fault;
            if (mmio_accept)
                mmio_rsp_data <=
                    word_access && status_selected && !mmio_req_write ? status
                                                                      : 0;

            if (write_accept)
            begin
                case (mmio_req_addr)
                    `TEXEL_PIPELINE_V1_REG_DEST:
                        shadow_dest <= mmio_req_data;
                    `TEXEL_PIPELINE_V1_REG_COUNT:
                        shadow_count <= mmio_req_data;
                    `TEXEL_PIPELINE_V1_REG_POS:
                        shadow_pos <= mmio_req_data;
                    `TEXEL_PIPELINE_V1_REG_STEP:
                        shadow_step <= mmio_req_data;
                    `TEXEL_PIPELINE_V1_REG_SOURCE:
                        shadow_source <= mmio_req_data;
                    `TEXEL_PIPELINE_V1_REG_WALL_GEOMETRY:
                        shadow_geometry <= mmio_req_data;
                    `TEXEL_PIPELINE_V1_REG_WALL_SCALE:
                        shadow_scale <= mmio_req_data;
                    `TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_BEGIN: begin
                        context_open <= 1;
                        context_bank <= next_context;
                        context_index <= 0;
                    end
                    `TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_DATA:
                        if (context_open && !context_complete)
                        begin
                            context_words[context_write_index] <= mmio_req_data;
                            context_index <= context_index + 1'b1;
                        end
                    `TEXEL_PIPELINE_V1_REG_STATUS:
                        if (|(mmio_req_data & `TEXEL_PIPELINE_V1_STATUS_ERROR))
                            sticky_error <= 0;
                    default:
                        ;
                endcase
            end
            if (setup_error || pixel_error ||
                (write_accept &&
                 ((submit && !submit_legal) ||
                  (context_data && (!context_open || context_complete)))))
                sticky_error <= 1;

            if (enqueue)
            begin
                if (legacy_go)
                    queue[queue_write] <= {column_go ? OP_COLUMN : OP_SPAN,
                                           shadow_dest,
                                           shadow_count,
                                           shadow_pos,
                                           shadow_step,
                                           shadow_source,
                                           mmio_req_data};
                else if (wall_go)
                    queue[queue_write] <=
                        {OP_WALL,         95'b0,        context_bank,
                         shadow_geometry, shadow_scale, mmio_req_data};
                else
                    queue[queue_write] <=
                        {plane_go ? OP_PLANE : OP_CLEAR, 160'b0, mmio_req_data};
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
            if (setup_start)
            begin
                active_wall <= head_op == OP_WALL;
                active_bank <= head[96];
            end
            else if (setup_done)
                active_wall <= 0;
        end
    end

    wire head_pixel_valid = !setup_active && queue_level != 0 && head_legacy;
    wire legacy_pixel_valid = !reset && mmio_req_valid && mmio_req_write &&
                              word_access && bypass_legacy && legacy_legal;
    wire pixel_command_valid =
             setup_pixel_valid || head_pixel_valid || legacy_pixel_valid;
    wire pixel_command_column = setup_pixel_valid  ? setup_pixel_column
                                : head_pixel_valid ? head_op == OP_COLUMN
                                                   : column_go;
    wire [31 : 0] pixel_command_dest = setup_pixel_valid  ? setup_pixel_dest
                                       : head_pixel_valid ? head[191 : 160]
                                                          : shadow_dest;
    wire [31 : 0] pixel_command_count = setup_pixel_valid  ? setup_pixel_count
                                        : head_pixel_valid ? head[159 : 128]
                                                           : shadow_count;
    wire [31 : 0] pixel_command_pos = setup_pixel_valid  ? setup_pixel_pos
                                      : head_pixel_valid ? head[127 : 96]
                                                         : shadow_pos;
    wire [31 : 0] pixel_command_step = setup_pixel_valid  ? setup_pixel_step
                                       : head_pixel_valid ? head[95 : 64]
                                                          : shadow_step;
    wire [31 : 0] pixel_command_source = setup_pixel_valid  ? setup_pixel_source
                                         : head_pixel_valid ? head[63 : 32]
                                                            : shadow_source;
    wire [31 : 0] pixel_command_cmap = setup_pixel_valid  ? setup_pixel_cmap
                                       : head_pixel_valid ? head[31 : 0]
                                                          : mmio_req_data;

    wire setup_req_valid, setup_req_ready, setup_rsp_valid;
    wire [31 : 0] setup_req_addr;
    wire pixel_req_valid, pixel_req_ready, pixel_req_write;
    wire [31 : 0] pixel_req_addr, pixel_req_data;
    wire [3 : 0] pixel_req_mask;
    reg held_setup, setup_waiting;

    // Pixel reads and writes win a free port. Once a request is offered and
    // stalls, keep its owner and payload until the external arbiter grants it.
    wire select_setup = held_setup || (!pixel_req_valid && setup_req_valid);
    assign sram_req_valid = select_setup ? setup_req_valid : pixel_req_valid;
    assign sram_req_write = !select_setup && pixel_req_write;
    assign sram_req_addr = select_setup ? setup_req_addr : pixel_req_addr;
    assign sram_req_data = select_setup ? 32'b0 : pixel_req_data;
    assign sram_req_mask = select_setup ? 4'hf : pixel_req_mask;
    assign setup_req_ready = select_setup && sram_req_ready;
    assign pixel_req_ready = !select_setup && sram_req_ready;
    assign setup_rsp_valid = !reset && setup_waiting && sram_rsp_valid;
    wire pixel_rsp_valid = !reset && !setup_waiting && sram_rsp_valid;
    wire setup_accepted = setup_req_valid && setup_req_ready;

    always @(posedge clk)
    begin
        if (reset)
        begin
            held_setup <= 0;
            setup_waiting <= 0;
        end
        else
        begin
            held_setup <= select_setup && setup_req_valid && !setup_req_ready;
            // The SRAM returns accepted reads on the following edge, when
            // the pixel engine may already be issuing a different request.
            setup_waiting <= setup_accepted;
        end
    end

    texel_setup #(.SRAM_BASE(SRAM_BASE),
                  .SRAM_MASK(SRAM_MASK))
        setup(.clk(clk),
              .reset(reset),
              .start(setup_start),
              .start_wall(head_op == OP_WALL),
              .start_clear(head_op == OP_CLEAR),
              .start_payload(head[31 : 0]),
              .start_geometry(head[95 : 64]),
              .start_scale(head[63 : 32]),
              .wall_context(wall_context),
              .active(setup_active),
              .done(setup_done),
              .error(setup_error),
              .read_valid(setup_req_valid),
              .read_ready(setup_req_ready),
              .read_rsp_valid(setup_rsp_valid),
              .read_addr(setup_req_addr),
              .read_rsp_data(sram_rsp_data),
              .pixel_valid(setup_pixel_valid),
              .pixel_column(setup_pixel_column),
              .pixel_ready(pixel_ready),
              .pixel_error(pixel_error),
              .pixel_dest(setup_pixel_dest),
              .pixel_count(setup_pixel_count),
              .pixel_pos(setup_pixel_pos),
              .pixel_step(setup_pixel_step),
              .pixel_source(setup_pixel_source),
              .pixel_cmap(setup_pixel_cmap));

    texel_pipeline #(.SRAM_BASE(SRAM_BASE),
                     .SRAM_MASK(SRAM_MASK),
                     .DIRECT_COMMANDS(1))
        pixels(.clk(clk),
               .reset(reset),
               .mmio_req_valid(1'b0),
               .mmio_req_write(1'b0),
               .mmio_req_addr(5'b0),
               .mmio_req_mask(4'b0),
               .mmio_req_data(32'b0),
               .mmio_req_ready(),
               .mmio_req_can_fault(),
               .mmio_rsp_valid(),
               .mmio_rsp_fault(),
               .mmio_rsp_data(),
               .command_valid(pixel_command_valid),
               .command_column(pixel_command_column),
               .command_dest(pixel_command_dest),
               .command_count(pixel_command_count),
               .command_pos(pixel_command_pos),
               .command_step(pixel_command_step),
               .command_source(pixel_command_source),
               .command_cmap(pixel_command_cmap),
               .command_ready(pixel_ready),
               .command_error(pixel_error),
               .command_busy(pixel_busy),
               .command_queue_level(pixel_queue_level),
               .sram_req_valid(pixel_req_valid),
               .sram_req_write(pixel_req_write),
               .sram_req_addr(pixel_req_addr),
               .sram_req_data(pixel_req_data),
               .sram_req_mask(pixel_req_mask),
               .sram_req_ready(pixel_req_ready),
               .sram_rsp_valid(pixel_rsp_valid),
               .sram_rsp_data(sram_rsp_data),
               .sram_snoop_valid(sram_snoop_valid),
               .sram_snoop_base(sram_snoop_base),
               .sram_snoop_mask(sram_snoop_mask)
`ifdef VERILATOR
                   ,
               .sim_busy()
`endif
        );

`ifdef TEXEL_PIPELINE_V1_FORMAL
`include "texel_pipeline_v1_properties.svh"
`endif
endmodule
