// Standalone Arty A7 pin check. No processor, PLL or firmware required.
module arty_a7_lights
    (input wire clk100, reset_n, rx,
     output wire tx,
     output wire [3 : 0] led);
    (* async_reg = "true" *) reg [1 : 0] run_sync = 0;
    reg [25 : 0] count = 0;
    always @(posedge clk100)
    begin
        run_sync <= {run_sync[0], reset_n};
        if (!run_sync[1])
            count <= 0;
        else
            count <= count + 1'b1;
    end

    // Advance from LD4 through LD7 every 2^24 input clocks (168 ms).
    assign led = run_sync[1] ? (4'b0001 << count[25 : 24]) : 4'b1111;
    assign tx = rx;
endmodule
