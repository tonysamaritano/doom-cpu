// The harness delays mem_run independently on the two routes to the
// synchronizers. The on-board domains and queues supply all other timing.
module arty_reset_test
    #(parameter [31 : 0] RESET_PC = 0,
      parameter integer CLOCK_HZ = 0)
    (input wire cpu_clk, gfx_clk, clk, reset_n, calibrated, cal_gfx, cal_cpu,
     input wire [1 : 0] broken,
     output wire controller_reset, mem_run, running, gfx_ok, halted,
     output wire req_valid, req_write,
     input wire req_ready,
     output wire [23 : 0] req_addr,
     output wire [127 : 0] req_data,
     output wire [15 : 0] req_mask,
     input wire rsp_valid,
     input wire [127 : 0] rsp_data,
     output reg [31 : 0] ghost_answer, ghost_done, extra_gpop, extra_mpop,
                         stray_sram,
     output wire capturing, spibusy, stalled_go, pendread, filling_, fifo_full,
                 pending_high);

    wire normal_run;
    arty_startup startup(.clk(clk),
                         .locked(1'b1),
                         .cpu_locked(1'b1),
                         .reset_n(reset_n),
                         .reset(controller_reset));
    arty_calibration release_control(.clk(clk),
                                     .calibrated(calibrated &&
                                                 !controller_reset),
                                     .mem_run(mem_run));
    arty_run_sync domains(.cpu_clk(cpu_clk),
                          .gfx_clk(gfx_clk),
                          .cal_cpu(cal_cpu),
                          .cal_gfx(cal_gfx),
                          .running(normal_run),
                          .gfx_ok(gfx_ok));

    // Both negative controls bypass the direct CPU reset. The first waits
    // for graphics reset to propagate back. Three extra CPU stages in the
    // second let the graphics clock clear the completion toggle and let
    // both reply synchronizer stages sample it before the CPU stops.
    reg [2 : 0] delayed_run = 0;
    always @(posedge cpu_clk)
        delayed_run <= {delayed_run[1 : 0], domains.cpu_run[3]};
    assign running = broken[1]   ? delayed_run[2]
                     : broken[0] ? domains.cpu_run[3]
                                 : normal_run;

    wire unused_tx, unused_executing, unused_retire, unused_draw,
         unused_load_wait;
    wire [31 : 0] unused_pc;
    wire unused_lcd_clk, unused_lcd_din, unused_lcd_cs_n, unused_lcd_dc,
         unused_lcd_reset_n, unused_lcd_bl;
    cached_soc #(.RESET_PC(RESET_PC),
                 .CLOCK_HZ(CLOCK_HZ),
                 .ENABLE_LCD(1))
        s(.clk(cpu_clk),
          .reset(!running),
          .gfx_clk(gfx_clk),
          .gfx_reset(!gfx_ok),
          .mem_clk(clk),
          .mem_reset(!mem_run),
          .rx(1'b1),
          .btn0(1'b0),
          .buttons(1'b0),
          .eth_rx_clk(1'b0),
          .eth_tx_clk(1'b0),
          .eth_rx_dv(1'b0),
          .eth_rxerr(1'b0),
          .eth_rxd(4'b0),
          .eth_tx_en(),
          .eth_txd(),
          .flash_clk(),
          .flash_cs_n(),
          .flash_mosi(),
          .flash_miso(1'b0),
          .sd_miso(1'b1),
          .sd_cs_n(),
          .sd_clk(),
          .sd_mosi(),
          .tft_data(),
          .tft_wr_n(),
          .tx(unused_tx),
          .halted(halted),
          .executing(unused_executing),
          .lcd_clk(unused_lcd_clk),
          .lcd_din(unused_lcd_din),
          .lcd_cs_n(unused_lcd_cs_n),
          .lcd_dc(unused_lcd_dc),
          .lcd_reset_n(unused_lcd_reset_n),
          .lcd_bl(unused_lcd_bl),
          .req_valid(req_valid),
          .req_write(req_write),
          .req_ready(req_ready),
          .req_addr(req_addr),
          .req_data(req_data),
          .req_mask(req_mask),
          .rsp_valid(rsp_valid),
          .rsp_data(rsp_data),
          .retire_valid(unused_retire),
          .retire_pc(unused_pc),
          .sim_draw(unused_draw),
          .sim_load_wait(unused_load_wait));

    assign capturing = s.video.copying;
    assign spibusy = !s.video.idle;
    assign stalled_go = s.video.offer && s.video.control && !s.video.io_ready;
    assign pendread = s.video.pending;
    // Reset can mimic a new reply only after a high toggle was observed.
    assign pending_high = pendread && s.video.observed;
    assign filling_ = s.cache.pending;
    assign fifo_full = !s.video.commands.wr_ready;

    // Simulation counters can observe both ends of each crossing. A reset
    // discards outstanding work at its consumer, but preserves error totals.
    reg [31 : 0] gfx_sent, gfx_taken, gfx_finished, gfx_answered;
    reg [31 : 0] mem_sent, mem_taken, mem_finished, mem_answered;
    initial
    begin
        gfx_sent = 0;
        gfx_taken = 0;
        gfx_finished = 0;
        gfx_answered = 0;
        mem_sent = 0;
        mem_taken = 0;
        mem_finished = 0;
        mem_answered = 0;
        ghost_answer = 0;
        ghost_done = 0;
        extra_gpop = 0;
        extra_mpop = 0;
        stray_sram = 0;
    end

    always @(posedge cpu_clk)
    begin
        if (!running)
        begin
            gfx_answered <= gfx_finished;
            mem_answered <= mem_finished;
        end
        else
        begin
            if (s.video.commands.wr_valid && s.video.commands.wr_ready)
                gfx_sent <= gfx_sent + 1'b1;
            if (s.cache.commands.wr_valid && s.cache.commands.wr_ready)
                mem_sent <= mem_sent + 1'b1;
            if (s.video.answer)
            begin
                gfx_answered <= gfx_answered + 1'b1;
                if (gfx_answered >= gfx_finished)
                    ghost_answer <= ghost_answer + 1'b1;
            end
            if (s.cache.done)
            begin
                mem_answered <= mem_answered + 1'b1;
                if (mem_answered >= mem_finished)
                    ghost_done <= ghost_done + 1'b1;
            end
        end
    end

    always @(posedge gfx_clk)
    begin
        if (!gfx_ok)
            gfx_taken <= gfx_sent;
        else
        begin
            if (s.video.reading && (s.video.snapshot  ? s.video.captured
                                    : s.video.control ? s.video.io_response
                                                      : s.video.cpu_response))
                gfx_finished <= gfx_finished + 1'b1;
            if (s.video.commands.rd_valid && s.video.commands.rd_ready)
            begin
                gfx_taken <= gfx_taken + 1'b1;
                if (gfx_taken >= gfx_sent)
                    extra_gpop <= extra_gpop + 1'b1;
            end
            // Diagnostic only. Already queued work can still write until
            // the graphics domain samples its own synchronous reset.
            if (!running && s.video.ram_valid && s.video.ram_write)
                stray_sram <= stray_sram + 1'b1;
        end
    end

    always @(posedge clk)
    begin
        if (!mem_run)
            mem_taken <= mem_sent;
        else
        begin
            // Only the final beat completes a cache refill.
            if ((s.cache.ddr.i_fill || s.cache.ddr.d_fill) &&
                &s.cache.ddr.fill_addr[1 : 0])
                mem_finished <= mem_finished + 1'b1;
            if (s.cache.commands.rd_valid && s.cache.commands.rd_ready)
            begin
                mem_taken <= mem_taken + 1'b1;
                if (mem_taken >= mem_sent)
                    extra_mpop <= extra_mpop + 1'b1;
            end
        end
    end
endmodule
