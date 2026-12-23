// Arty A7-100T. Keep the calibrated DDR3 PHY on its own four clocks.
// The application starts in the boot ROM only after memory is available.
module arty_a7_e1m1
    #(parameter integer ENABLE_TP1 = 1, CPU_MHZ = 65, GFX_DIVIDE = 40,
      parameter integer BAUD = 500000, I_INDEX_BITS = 10, D_INDEX_BITS = 9,
      parameter [31 : 0] DDR_BASE = 32'h20000000, SCRATCH_BASE = 32'h10000000,
                         GRAPHICS_BASE = 32'h10040000, TP1_BASE = 32'h40000040,
                         LCD_BASE = 32'h400000a0, UART_BASE = 32'h40000000,
                         PERF_BASE = 32'h40000080)
    (input wire clk100, reset_n, rx,
     output wire tx,
`ifdef ARTY_LCD_PINS
     output wire lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl,
`endif
     output wire [3 : 0] led,
     output wire ddr3_ck_p, ddr3_ck_n, ddr3_reset_n, ddr3_cke, ddr3_cs_n,
                 ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_odt,
     output wire [13 : 0] ddr3_addr,
     output wire [2 : 0] ddr3_ba,
     output wire [1 : 0] ddr3_dm,
     inout wire [15 : 0] ddr3_dq,
     inout wire [1 : 0] ddr3_dqs_p, ddr3_dqs_n);
`ifdef ARTY_LCD_PINS
    localparam ENABLE_LCD = 1;
`else
    localparam ENABLE_LCD = 0;
    wire lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl;
    wire unused_lcd =
             |{lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl};
`endif
    wire feedback, locked, clk, ddr, ref200, ddr90;
    wire [5 : 0] clocks;
    wire cpu_clk, gfx_clk, cpu_locked;
    localparam CPU_DIVIDE = CPU_MHZ == 65 ? 10 : (1000 / CPU_MHZ);
    localparam UART_DIVIDE = (CPU_MHZ * 1000000 + BAUD / 2) / BAUD;
    generate
        if ((CPU_MHZ != 65 && CPU_DIVIDE * CPU_MHZ != 1000) || GFX_DIVIDE < 1 ||
            GFX_DIVIDE > 126 || UART_DIVIDE < 4)
        begin : invalid_clock
            unsupported_arty_clock invalid();
        end
    endgenerate
    PLLE2_BASE #(.CLKIN1_PERIOD(10.0),
                 .DIVCLK_DIVIDE(1),
                 .CLKFBOUT_MULT(10),
                 .CLKOUT0_DIVIDE(12),
                 .CLKOUT1_DIVIDE(3),
                 .CLKOUT2_DIVIDE(5),
                 .CLKOUT3_DIVIDE(3),
                 .CLKOUT3_PHASE(90.0),
                 .CLKOUT4_DIVIDE(CPU_DIVIDE),
                 .CLKOUT5_DIVIDE(GFX_DIVIDE))
        pll(.CLKIN1(clk100),
            .CLKFBIN(feedback),
            .CLKFBOUT(feedback),
            .CLKOUT0(clocks[0]),
            .CLKOUT1(clocks[1]),
            .CLKOUT2(clocks[2]),
            .CLKOUT3(clocks[3]),
            .CLKOUT4(clocks[4]),
            .CLKOUT5(clocks[5]),
            .LOCKED(locked),
            .RST(1'b0),
            .PWRDWN(1'b0));
    BUFG controller_clock(.I(clocks[0]),
                          .O(clk));
    BUFG memory_clock(.I(clocks[1]),
                      .O(ddr));
    BUFG reference_clock(.I(clocks[2]),
                         .O(ref200));
    BUFG quadrature_clock(.I(clocks[3]),
                          .O(ddr90));

    BUFG graphics_clock(.I(clocks[5]),
                        .O(gfx_clk));
    generate
        if (CPU_MHZ == 65)
        begin : high_speed
            // A buffered 100 MHz copy of the DDR reference feeds a second
            // PLL. The CPU never clocks the DDR controller or graphics RAM.
            wire ref100, local_feedback, core_output;
            wire [4 : 0] unused_clocks;
            BUFG reference(.I(clocks[4]),
                           .O(ref100));
            PLLE2_BASE #(.CLKIN1_PERIOD(10.0),
                         .DIVCLK_DIVIDE(1),
                         .CLKFBOUT_MULT(13),
                         .CLKOUT0_DIVIDE(20))
                cpu_pll(.CLKIN1(ref100),
                        .CLKFBIN(local_feedback),
                        .CLKFBOUT(local_feedback),
                        .CLKOUT0(core_output),
                        .CLKOUT1(unused_clocks[0]),
                        .CLKOUT2(unused_clocks[1]),
                        .CLKOUT3(unused_clocks[2]),
                        .CLKOUT4(unused_clocks[3]),
                        .CLKOUT5(unused_clocks[4]),
                        .LOCKED(cpu_locked),
                        .RST(!locked),
                        .PWRDWN(1'b0));
            BUFG processor_clock(.I(core_output),
                                 .O(cpu_clk));
        end
        else
        begin : direct
            BUFG processor_clock(.I(clocks[4]),
                                 .O(cpu_clk));
            assign cpu_locked = locked;
        end
    endgenerate

    (* async_reg = "true" *) reg [1 : 0] run_sync;
    reg [19 : 0] startup;
    initial
    begin
        run_sync = 0;
        startup = 0;
    end
    wire reset = !startup[19];
    always @(posedge clk)
    begin
        run_sync <= {run_sync[0], locked && cpu_locked && reset_n};
        if (!run_sync[1])
            startup <= 0;
        else if (reset)
            startup <= startup + 1'b1;
    end

    wire calibrated, stb, we, ready, ack;
    wire [23 : 0] addr;
    wire [127 : 0] wdata, rdata;
    wire [4 : 0] unused_debug;
    wire [15 : 0] mask;
    xc7_ddr3 memory(.clk(clk),
                    .clk_ddr(ddr),
                    .clk_ref(ref200),
                    .clk_ddr90(ddr90),
                    .reset(reset),
                    .calibrated(calibrated),
                    .debug_state(unused_debug),
                    .req_valid(stb),
                    .req_ready(ready),
                    .req_write(we),
                    .req_addr(addr),
                    .req_data(wdata),
                    .req_mask(mask),
                    .rsp_valid(ack),
                    .rsp_data(rdata),
                    .ddr3_ck_p(ddr3_ck_p),
                    .ddr3_ck_n(ddr3_ck_n),
                    .ddr3_reset_n(ddr3_reset_n),
                    .ddr3_cke(ddr3_cke),
                    .ddr3_cs_n(ddr3_cs_n),
                    .ddr3_ras_n(ddr3_ras_n),
                    .ddr3_cas_n(ddr3_cas_n),
                    .ddr3_we_n(ddr3_we_n),
                    .ddr3_addr(ddr3_addr),
                    .ddr3_ba(ddr3_ba),
                    .ddr3_dq(ddr3_dq),
                    .ddr3_dqs_p(ddr3_dqs_p),
                    .ddr3_dqs_n(ddr3_dqs_n),
                    .ddr3_dm(ddr3_dm),
                    .ddr3_odt(ddr3_odt));

    // Shared cold reset cancels all queued work. The boot CPU is released
    // last so its first request cannot precede the slower graphics reset.
    // Assert graphics reset after two samples of calibration loss, before
    // a cleared CPU write pointer could be mistaken for a new command.
    (* async_reg = "true", keep = 1 *) reg [1 : 0] gfx_run;
    (* async_reg = "true", keep = 1 *) reg [3 : 0] cpu_run;
    (* async_reg = "true" *) reg [1 : 0] cpu_calibrated;
    wire running = cpu_calibrated[1] && cpu_run[3];
    initial
    begin
        gfx_run = 0;
        cpu_run = 0;
        cpu_calibrated = 0;
    end
    always @(posedge gfx_clk)
        gfx_run <= {gfx_run[0], calibrated};
    // On loss of calibration, stop the CPU directly. Routing assertion
    // through gfx_clk would let a cleared completion toggle resemble an ACK.
    always @(posedge cpu_clk)
    begin
        cpu_calibrated <= {cpu_calibrated[0], calibrated};
        cpu_run <= {cpu_run[2 : 0], gfx_run[1]};
    end
    wire halted, executing;
`ifdef VERILATOR
    wire unused_retire, unused_draw, unused_load_wait;
    wire [31 : 0] unused_pc;
`endif
    arty_e1m1_soc #(.ENABLE_TP1(ENABLE_TP1),
                    .ENABLE_LCD(ENABLE_LCD),
                    .LCD_BASE(LCD_BASE),
                    .UART_CLKS_PER_BIT(UART_DIVIDE),
                    .I_INDEX_BITS(I_INDEX_BITS),
                    .D_INDEX_BITS(D_INDEX_BITS),
                    .DDR_BASE(DDR_BASE),
                    .SCRATCH_BASE(SCRATCH_BASE),
                    .GRAPHICS_BASE(GRAPHICS_BASE),
                    .TP1_BASE(TP1_BASE),
                    .UART_BASE(UART_BASE),
                    .PERF_BASE(PERF_BASE))
        system_on_chip(.clk(cpu_clk),
                       .reset(!running),
                       .gfx_clk(gfx_clk),
                       .gfx_reset(!gfx_run[1]),
                       .mem_clk(clk),
                       .mem_reset(!calibrated),
                       .rx(rx),
                       .tx(tx),
                       .lcd_clk(lcd_clk),
                       .lcd_din(lcd_din),
                       .lcd_cs_n(lcd_cs_n),
                       .lcd_dc(lcd_dc),
                       .lcd_reset_n(lcd_reset_n),
                       .lcd_bl(lcd_bl),
                       .halted(halted),
                       .executing(executing),
                       .req_valid(stb),
                       .req_ready(ready),
                       .req_write(we),
                       .req_addr(addr),
                       .req_data(wdata),
                       .req_mask(mask),
`ifdef VERILATOR
                       .retire_valid(unused_retire),
                       .retire_pc(unused_pc),
                       .sim_draw(unused_draw),
                       .sim_load_wait(unused_load_wait),
`endif
                       .rsp_valid(ack),
                       .rsp_data(rdata));
    assign led = {halted, executing, running, calibrated};
endmodule
