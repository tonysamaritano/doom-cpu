// Synchronous memory and TP1 share a graphics clock. One ordered FIFO
// carries both register operations and uncached graphics accesses. No CPU
// grant, write snoop or SRAM response crosses the clock boundary directly.
module cached_graphics
    #(parameter integer ENABLE_TP1 = 1, ENABLE_LCD = 0, ENABLE_STREAM = 0,
                        ENABLE_TFT = 0, CLOCK_HZ = 0,
      parameter [31 : 0] GRAPHICS_BASE = 32'h10040000,
                         GRAPHICS_MASK = 32'hfffc0000)
    (input wire clk, reset, gfx_clk, gfx_reset, btn0,
     input wire req_valid, req_write, req_control, req_lcd,
     input wire [31 : 0] req_addr, req_data,
     input wire [3 : 0] req_mask,
     output wire req_ready, rsp_valid, rsp_available,
     output wire [7 : 0] tft_data,
     output wire tft_wr_n,
     output wire lcd_clk, lcd_din,
     output wire lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl,
     output wire dma_put, dma_commit,
     output wire [8 : 0] dma_address,
     output wire [31 : 0] dma_data,
     output wire [10 : 0] dma_length,
     input wire dma_space,
     output reg rsp_fault,
     output reg [31 : 0] rsp_data
`ifdef VERILATOR
     ,
     output wire sim_draw
`endif
    );
    if (CLOCK_HZ <= 0)
    begin : invalid_clock
        clock_hz_must_be_positive invalid();
    end

    // TP1 reports unsupported directions, offsets and masks as access
    // faults. Use its decoder before enqueue so posting cannot hide a
    // fault. Invalid job contents still set TP1's sticky STATUS error.
    wire control_fault;
    texel_pipeline_v1_access access(.addr(req_addr[5 : 0]),
                                    .write(req_write),
                                    .mask(req_mask),
                                    .fault(control_fault));
    // LCD configuration and the staging palette live in the CPU domain.
    // PRESENT enters the queue as a read barrier. Neither framebuffer nor
    // palette writes can pass its snapshot, even if the CPU posts it.
    wire idle, palette_ready;
    wire [1 : 0] reg_id = req_addr[3 : 2];
    // Decode each register independently. A local write never needs to
    // wait for PRESENT or traverse the TP1 fault path.
    wire lcd_word = ENABLE_LCD != 0 && &req_mask;
    wire config_ok =
             reg_id == 0 &&
             (ENABLE_STREAM != 0 ? idle && !(|req_data[31 : 22])
                                 : !(|req_data[31 : 4]) && !(&req_data[3 : 2]));
    wire palette_ok = reg_id == 1 && !(|req_data[31 : 24]);
    wire post_ok = reg_id == 2 && ENABLE_STREAM != 0 && !(|req_data[31 : 1]);
    wire lcd_fault =
             !lcd_word ||
             (req_write ? !(config_ok || palette_ok || post_ok) : reg_id == 1);
    wire reject = req_lcd ? lcd_fault
                          : req_control && (ENABLE_TP1 == 0 || control_fault);
    wire present = req_lcd && lcd_word && (req_write ? post_ok : reg_id == 2);
    wire local_access = req_lcd && !present;

    wire [31 : 0] frames;
    wire replay;
    // Firmware checks this capability before posting panel-only frames.
    wire panel_capable = ENABLE_STREAM != 0;
    wire [31 : 0] local_data = reg_id == 0
                                   ? {29'b0, panel_capable, replay, idle}
                                   : frames;

    // A write completes when queued. A read blocks all subsequent CPU
    // requests until its own response has crossed back. The single read
    // owner keeps the reply payload stable through synchronization.
    // A stream PRESENT write posts the capture. Keep ownership of the
    // graphics port until its reply. Other CPU traffic may proceed.
    reg pending, returning, observed, presenting, posted;
    reg completed;
    reg [32 : 0] reply;
    (* async_reg = "true" *) reg [1 : 0] reply_sync;
    wire space;
    wire available = !reset && !pending && space;
    assign req_ready = available && (!present || idle);
    // The data slot can look ahead to the registered reply. Only
    // rsp_valid delivers it, and reset cancels the delivery.
    assign rsp_available = returning;
    assign rsp_valid = !reset && returning;
    wire accepted = req_valid && req_ready;
    wire answer = pending && reply_sync[1] != observed && palette_ready;
    always @(posedge clk)
    begin
        if (reset)
        begin
            pending <= 0;
            presenting <= 0;
            posted <= 0;
            observed <= 0;
            reply_sync <= 0;
            returning <= 0;
            rsp_fault <= 0;
            rsp_data <= 0;
        end
        else
        begin
            reply_sync <= {reply_sync[0], completed};
            returning <= (answer && !posted) ||
                         (accepted && (req_write || reject || local_access));
            if (accepted)
            begin
                pending <= (!req_write || present) && !reject && !local_access;
                posted <= req_write && present;
                presenting <= present;
                rsp_fault <= reject;
                rsp_data <= local_access ? local_data : 0;
            end
            if (answer)
            begin
                pending <= 0;
                observed <= reply_sync[1];
                {rsp_fault, rsp_data} <= reply;
            end
        end
    end

    wire valid, ready;
    wire [70 : 0] command;
    async_fifo #(.WIDTH(71),
                 .ADDR_BITS(4))
        commands(.wr_clk(clk),
                 .wr_reset(reset),
                 .wr_valid(req_valid && !pending && !reject && !local_access &&
                           (!present || idle)),
                 .wr_ready(space),
                 .wr_data({present, req_control, req_write && !present,
                           req_addr, req_mask, req_data}),
                 .rd_clk(gfx_clk),
                 .rd_reset(gfx_reset),
                 .rd_valid(valid),
                 .rd_ready(ready),
                 .rd_data(command));

    reg active, reading, control, write, snapshot;
    reg [31 : 0] address, data;
    reg [3 : 0] mask;
    wire io_ready, io_response, io_fault;
    wire [31 : 0] io_data;
    wire cpu_ready, cpu_response;
    wire [31 : 0] memory_data;
    wire offer = active && !reading;
    wire take = offer && (snapshot || (control ? io_ready : cpu_ready));
    wire copying, captured;
    wire [13 : 0] source;
    wire lcd_write = req_valid && available && req_lcd && lcd_word && req_write;
    wire configure = lcd_write && config_ok;
    wire palette_write = lcd_write && palette_ok;
    wire start_capture = req_valid && available && present && idle;
    generate
        if (ENABLE_STREAM == 0)
        begin : no_dma
            wire unused_space = dma_space;
            assign {dma_put, dma_commit, dma_address, dma_data, dma_length} = 0;
        end
        if (ENABLE_TFT == 0)
        begin : no_parallel
            assign {tft_data, tft_wr_n} = 9'b1;
        end
        if (ENABLE_LCD != 0 && ENABLE_STREAM != 0)
        begin : with_stream
            wire unused_button = btn0;
            // One frozen image feeds both readers. Ethernet needs either
            // port only on REQUEST, always followed by a free SAMPLE cycle.
            wire [13 : 0] net_address, panel_address;
            wire [7 : 0] net_index, panel_index;
            wire net_idle, net_read, net_color, panel_busy, panel_read;
            wire [31 : 0] word;
            wire [15 : 0] pixel;
            wire launch = answer && presenting;
            reg network_only, panel_only;
            // The request bus can change immediately after a posted PRESENT.
            // Hold its destination through the cross-clock snapshot reply.
            always @(posedge clk)
                if (reset)
                    panel_only <= 0;
                else if (start_capture)
                    panel_only <= req_write && req_data[0];
            always @(posedge clk)
                if (reset)
                    network_only <= 0;
                else if (configure && req_data[21 : 16] == 28)
                    network_only <= req_data[0];

            // Prime the panel before the first game snapshot.
            wire prime = !lcd_bl && !panel_busy;
            assign replay = 0;
            assign idle = net_idle && !panel_busy && lcd_bl;
            frame_capture frame(.clk(clk),
                                .reset(reset),
                                .gfx_clk(gfx_clk),
                                .gfx_reset(gfx_reset),
                                .palette_write(palette_write),
                                .present(start_capture),
                                .data(req_data[23 : 0]),
                                .palette_ready(palette_ready),
                                .capture(offer && snapshot),
                                .copying(copying),
                                .source(source),
                                .source_data(memory_data),
                                .source_valid(cpu_response),
                                .captured(captured),
                                .read(net_read || panel_read),
                                .word_address(net_read ? net_address
                                                       : panel_address),
                                .word(word),
                                .index(net_color ? net_index : panel_index),
                                .pixel(pixel));
            indexed_scanout #(.CLOCK_HZ(CLOCK_HZ))
                video(.clk(clk),
                      .reset(reset),
                      .launch(launch && !panel_only),
                      .configure(configure),
                      .data(req_data[23 : 0]),
                      .idle(net_idle),
                      .frames(frames),
                      .read(net_read),
                      .palette_read(net_color),
                      .word_address(net_address),
                      .word(word),
                      .index(net_index),
                      .pixel(pixel),
                      .space(dma_space),
                      .put(dma_put),
                      .commit(dma_commit),
                      .address(dma_address),
                      .payload(dma_data),
                      .length(dma_length));
            wire panel_launch =
                     prime || (launch && (panel_only || !network_only));
            wire panel_grant = !(net_read || net_color);
            if (ENABLE_TFT != 0)
            begin : parallel_panel
                assign {lcd_clk, lcd_din} = 0;
                tft_scanout #(.CLOCK_HZ(CLOCK_HZ))
                    mirror(.clk(clk),
                           .reset(reset),
                           .launch(panel_launch),
                           .grant(panel_grant),
                           .busy(panel_busy),
                           .read(panel_read),
                           .word_address(panel_address),
                           .word(word),
                           .index(panel_index),
                           .pixel(pixel),
                           .data(tft_data),
                           .wr_n(tft_wr_n),
                           .cs_n(lcd_cs_n),
                           .dc(lcd_dc),
                           .reset_n(lcd_reset_n),
                           .initialized(lcd_bl));
            end
            else
            begin : serial_panel
                lcd_scanout #(.CLOCK_HZ(CLOCK_HZ))
                    mirror(.clk(clk),
                           .reset(reset),
                           .launch(panel_launch),
                           .grant(panel_grant),
                           .busy(panel_busy),
                           .read(panel_read),
                           .word_address(panel_address),
                           .word(word),
                           .index(panel_index),
                           .pixel(pixel),
                           .blank(!lcd_bl),
                           .mode(2'd0),
                           .speed(2'd2),
                           .lcd_clk(lcd_clk),
                           .lcd_din(lcd_din),
                           .lcd_cs_n(lcd_cs_n),
                           .lcd_dc(lcd_dc),
                           .lcd_reset_n(lcd_reset_n),
                           .lcd_bl(lcd_bl));
            end
        end
        if (ENABLE_LCD != 0 && ENABLE_STREAM == 0)
        begin : with_lcd
            // BTN0 is asynchronous. Require 10 ms at the new level on
            // both edges, so a held button can only request one replay.
            localparam integer TICKS = CLOCK_HZ / 100;
            localparam integer BITS = $clog2(TICKS);
            localparam integer LAST = TICKS - 1;
            (* async_reg = "true" *) reg [1 : 0] button_sync;
            reg [BITS - 1 : 0] duration;
            reg pressed, requested;
            assign replay = requested;
            always @(posedge clk)
            begin
                if (reset)
                begin
                    button_sync <= 0;
                    duration <= 0;
                    pressed <= 0;
                    requested <= 0;
                end
                else
                begin
                    button_sync <= {button_sync[0], btn0};
                    // Status polls never consume a press. CONFIG acknowledges
                    // it, with priority given to a simultaneous new press.
                    if (configure)
                        requested <= 0;
                    if (button_sync[1] == pressed)
                        duration <= 0;
                    else if (duration == LAST[BITS - 1 : 0])
                    begin
                        duration <= 0;
                        pressed <= button_sync[1];
                        if (button_sync[1])
                            requested <= 1;
                    end
                    else
                        duration <= duration + 1'b1;
                end
            end

            lcd_controller #(.CLOCK_HZ(CLOCK_HZ))
                display(.clk(clk),
                        .reset(reset),
                        .gfx_clk(gfx_clk),
                        .gfx_reset(gfx_reset),
                        .configure(configure),
                        .palette_write(palette_write),
                        .present(start_capture),
                        .launch(answer && presenting),
                        .data(req_data[23 : 0]),
                        .idle(idle),
                        .palette_ready(palette_ready),
                        .frames(frames),
                        .capture(offer && snapshot),
                        .copying(copying),
                        .source(source),
                        .source_data(memory_data),
                        .source_valid(cpu_response),
                        .captured(captured),
                        .lcd_clk(lcd_clk),
                        .lcd_din(lcd_din),
                        .lcd_cs_n(lcd_cs_n),
                        .lcd_dc(lcd_dc),
                        .lcd_reset_n(lcd_reset_n),
                        .lcd_bl(lcd_bl));
        end
        if (ENABLE_LCD == 0)
        begin : no_lcd
            wire unused_lcd = |{presenting, configure, palette_write,
                                start_capture, btn0};
            assign replay = 0;
            assign idle = 1;
            assign palette_ready = 1;
            assign frames = 0;
            assign copying = 0;
            assign captured = 0;
            assign source = 0;
            assign {lcd_clk, lcd_din} = 0;
            assign {lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl} = 4'b1000;
        end
    endgenerate

    // Replace a write only on its acceptance edge. This holds a blocked GO
    // stable and puts staging writes ahead of the GO that consumes them.
    // Hold a read through its response. The registered read tag excludes
    // the preceding write's acknowledgement even for adjacent requests.
    assign ready = !active || (take && write);
    always @(posedge gfx_clk)
    begin
        if (gfx_reset)
        begin
            completed <= 0;
            active <= 0;
            reading <= 0;
        end
        else
        begin
            if (ready)
            begin
                active <= valid;
                if (valid)
                    {snapshot, control, write, address, mask, data} <= command;
            end
            if (take && !write)
                reading <= 1;
            if (reading && (snapshot  ? captured
                            : control ? io_response
                                      : cpu_response))
            begin
                reply <= snapshot  ? 0
                         : control ? {io_fault, io_data}
                                   : {1'b0, memory_data};
                completed <= !completed;
                active <= 0;
                reading <= 0;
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
    // While the blocking read owns the head, reuse the CPU SRAM slot.
    // Requester zero always wins and has a one-cycle registered reply.
    wire cpu_request = (offer && !control && !snapshot) || copying;
    wire [31 : 0] cpu_address = copying
                                    ? {GRAPHICS_BASE[31 : 16], source, 2'b00}
                                    : address;
    sram_arbiter #(.REQUESTERS(2))
        arbiter(.clk(gfx_clk),
                .reset(gfx_reset),
                .req_valid({tp_valid, cpu_request}),
                .req_write({tp_write, write}),
                .req_addr({tp_addr, cpu_address}),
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
