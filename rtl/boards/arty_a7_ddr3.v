// Dedicated Arty A7-100T DDR3L test. The CPU is absent. All commands,
// measurements and reports use the controller's 12 ns clock.
module arty_a7_ddr3
    (input wire clk100, reset_n, rx,
     output wire tx,
     output wire [3 : 0] led,
     output wire ddr3_ck_p, ddr3_ck_n, ddr3_reset_n, ddr3_cke, ddr3_cs_n,
                 ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_odt,
     output wire [13 : 0] ddr3_addr,
     output wire [2 : 0] ddr3_ba,
     output wire [1 : 0] ddr3_dm,
     inout wire [15 : 0] ddr3_dq,
     inout wire [1 : 0] ddr3_dqs_p, ddr3_dqs_n);
    wire unused_clk4, unused_clk5;
    wire feedback, locked, clk, ddr, ref200, ddr90;
    wire [3 : 0] clocks;
    PLLE2_BASE #(.CLKIN1_PERIOD(10.0),
                 .DIVCLK_DIVIDE(1),
                 .CLKFBOUT_MULT(10),
                 .CLKOUT0_DIVIDE(12),
                 .CLKOUT1_DIVIDE(3),
                 .CLKOUT2_DIVIDE(5),
                 .CLKOUT3_DIVIDE(3),
                 .CLKOUT3_PHASE(90.0))
        pll(.CLKIN1(clk100),
            .CLKFBIN(feedback),
            .CLKFBOUT(feedback),
            .CLKOUT0(clocks[0]),
            .CLKOUT1(clocks[1]),
            .CLKOUT2(clocks[2]),
            .CLKOUT3(clocks[3]),
            .CLKOUT4(unused_clk4),
            .CLKOUT5(unused_clk5),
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
        run_sync <= {run_sync[0], locked && reset_n};
        if (!run_sync[1])
            startup <= 0;
        else if (reset)
            startup <= startup + 1'b1;
    end

    wire start, calibrated, stb, we, ready, ack;
    wire [23 : 0] addr, fail_addr;
    wire [127 : 0] wdata, rdata, fail_xor;
    wire [4 : 0] debug;
    wire [15 : 0] mask;
    wire [31 : 0] write_cycles, read_cycles, latency_cycles;
    wire [3 : 0] phase;
    xc7_ddr3 memory(.clk(clk),
                    .clk_ddr(ddr),
                    .clk_ref(ref200),
                    .clk_ddr90(ddr90),
                    .reset(reset),
                    .calibrated(calibrated),
                    .debug_state(debug),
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

    ddr3_bench traffic(.clk(clk),
                       .reset(reset),
                       .start(start),
                       .calibrated(calibrated),
                       .stb(stb),
                       .we(we),
                       .addr(addr),
                       .wdata(wdata),
                       .wmask(mask),
                       .stall(!ready),
                       .ack(ack),
                       .rdata(rdata),
                       .phase(phase),
                       .write_cycles(write_cycles),
                       .read_cycles(read_cycles),
                       .latency_cycles(latency_cycles),
                       .fail_addr(fail_addr),
                       .fail_xor(fail_xor));
    ddr3_console console(.clk(clk),
                         .reset(reset),
                         .rx(rx),
                         .tx(tx),
                         .start(start),
                         .calibrated(calibrated),
                         .debug_state(debug),
                         .phase(phase),
                         .write_cycles(write_cycles),
                         .read_cycles(read_cycles),
                         .latency_cycles(latency_cycles),
                         .fail_addr(fail_addr),
                         .fail_xor(fail_xor));
    wire failure = phase >= 7 && phase <= 10;
    assign led = {failure, phase == 6,
                  (phase >= 1 && phase <= 5) || phase == 11, calibrated};
endmodule
