// UG470 hands CCLK to the fabric after three USRCCLKO cycles. Wait four
// while the flash is deselected. Calibration loss deselects it immediately.
module arty_flash_startup
    #(parameter integer COPIES = 1)
    (input wire clk, running, selected_n, flash_clk,
     output wire flash_cs_n, cclk,
     output wire [COPIES - 1 : 0] reset);
    reg [3 : 0] count;
    initial
        count = 0;
    always @(posedge clk)
        if (!running)
            count <= 0;
        else if (reset[0])
            count <= count + 1'b1;

    // All copies sample the same D input. Keep them physically separate
    // so each group of CPU-clocked loads can have a nearby driver.
    wire hold = !running || (reset[0] && !(&count));
    genvar i;
    generate
        for (i = 0; i < COPIES; i = i + 1)
        begin : distribution
            (* keep = 1 *) reg local_reset;
            initial
                local_reset = 1;
            (* keep = 1 *) always @(posedge clk) local_reset <= hold;
            assign reset[i] = local_reset;
        end
    endgenerate
    assign flash_cs_n = !running || reset[0] || selected_n;
    assign cclk = reset[0] ? count[1] : flash_clk;
endmodule
