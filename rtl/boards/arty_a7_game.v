// Arty A7-100T. Keep the calibrated DDR3 PHY on its own four clocks.
// The application starts in the boot ROM only after memory is available.
module arty_a7_game
    #(parameter integer ENABLE_TP1 = 1, ENABLE_STREAM = 0, ENABLE_TFT = 0,
                        CPU_HZ = 65000000, GFX_DIVIDE = 40,
`ifdef CACHED_CONSOLE
      parameter integer INPUTS_BITS = 9, UART0_RX_DEPTH = 1,
                        UART0_RX_TRIGGER = 1, UART0_TX_DEPTH = 1,
                        UART0_TX_TRIGGER = 0,
`endif
      parameter integer BAUD = 500000, I_INDEX_BITS = 10, D_INDEX_BITS = 9)
    (input wire clk100, reset_n, rx,
     output wire tx,
`ifdef CACHED_CONSOLE
     input wire [7 : 0] buttons,
`elsif ARTY_LCD_PINS
     input wire btn0,
`endif
`ifdef ARTY_LCD_PINS
`ifdef CACHED_TFT
`ifdef CACHED_SD
     input wire sd_miso,
     output wire sd_mosi, sd_clk,
`endif
     output wire [7 : 0] tft_data,
     output wire tft_wr_n, tft_rd_n, sd_cs_n, lcd_cs_n, lcd_dc, lcd_reset_n,
`else
     output wire lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl,
`endif
`endif
`ifdef CACHED_ETHERNET
     input wire eth_rx_clk, eth_rx_dv, eth_rxerr, eth_tx_clk,
     input wire [3 : 0] eth_rxd,
     output wire eth_tx_en, eth_ref_clk, eth_rstn, eth_mdc,
     output wire [3 : 0] eth_txd,
`endif
`ifdef CACHED_FLASH
     input wire flash_miso,
     output wire flash_mosi, flash_cs_n, flash_wp_n, flash_hold_n,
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
`ifdef CACHED_TFT
    wire unused_initialized;
    assign tft_rd_n = 1;
`ifndef CACHED_SD
    assign sd_cs_n = 1;
`endif
`endif
`else
    localparam ENABLE_LCD = 0;
    wire lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl;
    wire unused_lcd =
             |{lcd_clk, lcd_din, lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl};
`endif
    wire feedback, locked, clk, ddr, ref200, ddr90;
    wire [5 : 0] clocks;
    wire cpu_clk, gfx_clk, cpu_locked;
    // Keep the qualified high_speed.cpu_pll instance name for both maps.
    // A nested generate inserts another hierarchy level in the netlist.
`ifdef ARTY_CPU_MMCM
    localparam DEDICATED = CPU_HZ == 66600000;
`else
    localparam DEDICATED = CPU_HZ == 65000000;
`endif
    localparam CPU_DIVIDE = DEDICATED ? 10 : (1000000000 / CPU_HZ);
    generate
        if ((!DEDICATED && CPU_DIVIDE * CPU_HZ != 1000000000) ||
            GFX_DIVIDE < 1 || GFX_DIVIDE > 126)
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
        if (DEDICATED)
        begin : high_speed
            // Use a dedicated clock generator on the buffered 100 MHz copy.
            // The CPU never clocks the DDR controller or graphics RAM.
            wire ref100, local_feedback, core_output;
            wire [4 : 0] unused_clocks;
            BUFG reference(.I(clocks[4]),
                           .O(ref100));
`ifdef ARTY_CPU_MMCM
            // 100 / 5 * 41.625 = 832.5 MHz VCO, divided by 12.5.
            MMCME2_BASE #(.CLKIN1_PERIOD(10.0),
                          .DIVCLK_DIVIDE(5),
                          .CLKFBOUT_MULT_F(41.625),
                          .CLKOUT0_DIVIDE_F(12.500))
`else
            PLLE2_BASE #(.CLKIN1_PERIOD(10.0),
                         .DIVCLK_DIVIDE(1),
                         .CLKFBOUT_MULT(13),
                         .CLKOUT0_DIVIDE(20))
`endif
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

    wire reset;
    arty_startup startup(.clk(clk),
                         .locked(locked),
                         .cpu_locked(cpu_locked),
                         .reset_n(reset_n),
                         .reset(reset));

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

    wire mem_run, gfx_ok, running;
    arty_calibration release_control(.clk(clk),
                                     .calibrated(calibrated),
                                     .mem_run(mem_run));
    arty_run_sync domains(.cpu_clk(cpu_clk),
                          .gfx_clk(gfx_clk),
                          .cal_cpu(mem_run),
                          .cal_gfx(mem_run),
                          .running(running),
                          .gfx_ok(gfx_ok));
`ifdef CACHED_FLASH
`ifdef CACHED_STREAM
    localparam integer RESET_COPIES = 6;
`else
    localparam integer RESET_COPIES = 1;
`endif
    wire [RESET_COPIES - 1 : 0] startup_reset;
    wire flash_clk, selected_n, cclk;
    arty_flash_startup #(.COPIES(RESET_COPIES))
        handover(.clk(cpu_clk),
                 .running(running),
                 .selected_n(selected_n),
                 .flash_clk(flash_clk),
                 .flash_cs_n(flash_cs_n),
                 .cclk(cclk),
                 .reset(startup_reset));
`ifdef CACHED_STREAM
    // Preserve the registered CPU reset on loss of calibration.
    wire [RESET_COPIES - 1 : 0] soc_reset = startup_reset;
`else
    wire soc_reset = !running || startup_reset;
`endif
    assign flash_wp_n = 1;
    assign flash_hold_n = 1;
    wire unused_cfg, unused_mclk, unused_eos, unused_preq;
    STARTUPE2 configuration(.CFGCLK(unused_cfg),
                            .CFGMCLK(unused_mclk),
                            .EOS(unused_eos),
                            .PREQ(unused_preq),
                            .CLK(1'b0),
                            .GSR(1'b0),
                            .GTS(1'b0),
                            .KEYCLEARB(1'b1),
                            .PACK(1'b0),
                            .USRCCLKO(cclk),
                            .USRCCLKTS(1'b0),
                            .USRDONEO(1'b1),
                            .USRDONETS(1'b1));
`else
    localparam integer RESET_COPIES = 1;
    wire soc_reset = !running;
`endif
`ifdef CACHED_ETHERNET
    // The PHY negotiates speed using the board straps. Forward a continuous
    // 25 MHz reference and leave management idle. RX and TX clocks come back
    // from the PHY and need not be synchronous with the reference.
    wire mii_rx, mii_tx;
    BUFG receive_clock(.I(eth_rx_clk),
                       .O(mii_rx));
    BUFG transmit_clock(.I(eth_tx_clk),
                        .O(mii_tx));
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"))
        reference_pin(.C(gfx_clk),
                      .CE(1'b1),
                      .D1(1'b1),
                      .D2(1'b0),
                      .R(1'b0),
                      .S(1'b0),
                      .Q(eth_ref_clk));
    assign eth_rstn = running;
    assign eth_mdc = 0;
`endif
`ifdef CACHED_POWER
    wire sample_valid;
    wire [95 : 0] sample_data;
    arty_xadc sensor(.clk(cpu_clk),
                     .reset(soc_reset[0]),
                     .valid(sample_valid),
                     .sample(sample_data));
`endif
    wire halted, executing;
`ifdef VERILATOR
    wire unused_retire, unused_draw, unused_load_wait;
    wire [31 : 0] unused_pc;
`endif
    cached_soc #(.RESET_COPIES(RESET_COPIES),
                 .ENABLE_TP1(ENABLE_TP1),
                 .ENABLE_LCD(ENABLE_LCD),
                 .ENABLE_STREAM(ENABLE_STREAM),
                 .ENABLE_TFT(ENABLE_TFT),
                 .CLOCK_HZ(CPU_HZ),
                 .UART0_BAUD(BAUD),
`ifdef CACHED_CONSOLE
                 .INPUTS_BITS(INPUTS_BITS),
                 .UART0_RX_DEPTH(UART0_RX_DEPTH),
                 .UART0_RX_TRIGGER(UART0_RX_TRIGGER),
                 .UART0_TX_DEPTH(UART0_TX_DEPTH),
                 .UART0_TX_TRIGGER(UART0_TX_TRIGGER),
`endif
                 .I_INDEX_BITS(I_INDEX_BITS),
                 .D_INDEX_BITS(D_INDEX_BITS))
        system_on_chip(.clk(cpu_clk),
                       .reset(soc_reset),
`ifdef CACHED_POWER
                       .sample_valid(sample_valid),
                       .sample_data(sample_data),
`endif
`ifdef CACHED_ETHERNET
                       .eth_rx_clk(mii_rx),
                       .eth_tx_clk(mii_tx),
                       .eth_rx_dv(eth_rx_dv),
                       .eth_rxerr(eth_rxerr),
                       .eth_rxd(eth_rxd),
                       .eth_tx_en(eth_tx_en),
                       .eth_txd(eth_txd),
`else
                       .eth_rx_clk(1'b0),
                       .eth_tx_clk(1'b0),
                       .eth_rx_dv(1'b0),
                       .eth_rxerr(1'b0),
                       .eth_rxd(4'b0),
                       .eth_tx_en(),
                       .eth_txd(),
`endif
`ifdef CACHED_FLASH
                       .flash_clk(flash_clk),
                       .flash_cs_n(selected_n),
                       .flash_mosi(flash_mosi),
                       .flash_miso(flash_miso),
`else
                       .flash_clk(),
                       .flash_cs_n(),
                       .flash_mosi(),
                       .flash_miso(1'b0),
`endif
`ifdef CACHED_SD
                       .sd_clk(sd_clk),
                       .sd_cs_n(sd_cs_n),
                       .sd_mosi(sd_mosi),
                       .sd_miso(sd_miso),
`endif
                       .gfx_clk(gfx_clk),
                       .gfx_reset(!gfx_ok),
                       .mem_clk(clk),
                       .mem_reset(!mem_run),
                       .rx(rx),
`ifdef CACHED_CONSOLE
                       // BTN0 is a console input. Leave the replay latch idle.
                       .btn0(1'b0),
                       .buttons({{(INPUTS_BITS - 8){1'b0}}, buttons}),
`elsif ARTY_LCD_PINS
                       .btn0(btn0),
                       .buttons(1'b0),
`else
                       .btn0(1'b0),
                       .buttons(1'b0),
`endif
                       .tx(tx),
`ifdef CACHED_TFT
                       .tft_data(tft_data),
                       .tft_wr_n(tft_wr_n),
                       .lcd_clk(),
                       .lcd_din(),
`else
                       .tft_data(),
                       .tft_wr_n(),
                       .lcd_clk(lcd_clk),
                       .lcd_din(lcd_din),
`endif
                       .lcd_cs_n(lcd_cs_n),
                       .lcd_dc(lcd_dc),
                       .lcd_reset_n(lcd_reset_n),
`ifdef CACHED_TFT
                       .lcd_bl(unused_initialized),
`else
                       .lcd_bl(lcd_bl),
`endif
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
