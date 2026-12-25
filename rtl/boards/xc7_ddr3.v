// 2 Gbit x16 DDR3L on a Series 7 HR bank. One request is one 16-byte
// burst. Hold requests while stalled. Both reads and writes retire in order.
// The client takes every response. It shares the controller clock and reset.
module xc7_ddr3
    #(parameter integer FAST_SIM = 0)
    (input wire clk, clk_ddr, clk_ref, clk_ddr90, reset,
     output wire calibrated,
     output wire [4 : 0] debug_state,
     input wire req_valid, req_write,
     output wire req_ready,
     input wire [23 : 0] req_addr,
     input wire [127 : 0] req_data,
     input wire [15 : 0] req_mask,
     output wire rsp_valid,
     output wire [127 : 0] rsp_data,
     output wire ddr3_ck_p, ddr3_ck_n, ddr3_reset_n, ddr3_cke, ddr3_cs_n,
                 ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_odt,
     output wire [13 : 0] ddr3_addr,
     output wire [2 : 0] ddr3_ba,
     output wire [1 : 0] ddr3_dm,
     inout wire [15 : 0] ddr3_dq,
     inout wire [1 : 0] ddr3_dqs_p, ddr3_dqs_n);

    // The IP samples reset internally. After even a one-cycle reset, wait
    // for the previous calibration to clear before accepting a new request.
    wire trained, stall, ack;
    reg wait_for_clear;
    initial
        wait_for_clear = 1;
    always @(posedge clk)
    begin
        if (reset)
            wait_for_clear <= 1;
        else if (!trained)
            wait_for_clear <= 0;
    end
    assign calibrated = !reset && !wait_for_clear && trained;
    assign req_ready = calibrated && !stall;
    assign rsp_valid = calibrated && ack;

    wire unused_err, unused_stall, unused_ack, unused_tx;
    wire [5 : 0] unused_aux;
    wire [31 : 0] unused_data;
    wire [26 : 0] unused_debug;
    // Four memory clocks per user cycle, 200 MHz reference for IDELAYCTRL.
    // Six tag bits keep the IP's optional inline-ECC slices in range during
    // elaboration. This port uses only bit 0 to identify writes. ECC is off.
    ddr3_top #(.CONTROLLER_CLK_PERIOD(12000),
               .DDR3_CLK_PERIOD(3000),
               .ROW_BITS(14),
               .COL_BITS(10),
               .BA_BITS(3),
               .BYTE_LANES(2),
               .SDRAM_CAPACITY(4'd3),
               .SPEED_BIN(2),
               .ODELAY_SUPPORTED(1'b0),
               .AUX_WIDTH(6),
               .ECC_ENABLE(2'b00),
               .BIST_MODE(2'b00),
               .MICRON_SIM(FAST_SIM != 0))
        controller(.i_controller_clk(clk),
                   .i_ddr3_clk(clk_ddr),
                   .i_ref_clk(clk_ref),
                   .i_ddr3_clk_90(clk_ddr90),
                   .i_rst_n(!reset),
                   .i_wb_cyc(1'b1),
                   .i_wb_stb(req_valid && calibrated),
                   .i_wb_we(req_write),
                   .i_wb_addr(req_addr),
                   .i_wb_data(req_data),
                   .i_wb_sel(req_mask),
                   .i_aux({5'b0, req_write}),
                   .o_wb_stall(stall),
                   .o_wb_ack(ack),
                   .o_wb_data(rsp_data),
                   .o_wb_err(unused_err),
                   .o_aux(unused_aux),
                   .i_wb2_cyc(1'b0),
                   .i_wb2_stb(1'b0),
                   .i_wb2_we(1'b0),
                   .i_wb2_addr(7'b0),
                   .i_wb2_sel(4'b0),
                   .i_wb2_data(32'b0),
                   .o_wb2_stall(unused_stall),
                   .o_wb2_ack(unused_ack),
                   .o_wb2_data(unused_data),
                   .uart_tx(unused_tx),
                   .i_user_self_refresh(1'b0),
                   .o_calib_complete(trained),
                   .o_debug1({unused_debug, debug_state}),
                   .o_ddr3_clk_p(ddr3_ck_p),
                   .o_ddr3_clk_n(ddr3_ck_n),
                   .o_ddr3_reset_n(ddr3_reset_n),
                   .o_ddr3_cke(ddr3_cke),
                   .o_ddr3_cs_n(ddr3_cs_n),
                   .o_ddr3_ras_n(ddr3_ras_n),
                   .o_ddr3_cas_n(ddr3_cas_n),
                   .o_ddr3_we_n(ddr3_we_n),
                   .o_ddr3_addr(ddr3_addr),
                   .o_ddr3_ba_addr(ddr3_ba),
                   .io_ddr3_dq(ddr3_dq),
                   .io_ddr3_dqs(ddr3_dqs_p),
                   .io_ddr3_dqs_n(ddr3_dqs_n),
                   .o_ddr3_dm(ddr3_dm),
                   .o_ddr3_odt(ddr3_odt));
endmodule
