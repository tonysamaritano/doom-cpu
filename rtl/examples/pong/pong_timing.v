`include "pong_geometry.vh"

module pong_timing
    (input wire clk,
     input wire reset,
     output reg [8 : 0] pixel_x,
     output reg [7 : 0] pixel_y,
     output wire video_active,
     output wire hsync,
     output wire vsync,
     output wire frame_tick);
    // 400 x 200 total pixels at 4.8 MHz yields 60 frames per second.
    localparam [8 : 0] H_SYNC_START = `PONG_WIDTH + 9'd16;
    localparam [8 : 0] H_SYNC_END = H_SYNC_START + 9'd32;
    localparam [8 : 0] H_LAST = H_SYNC_END + 9'd32 - 9'd1;
    localparam [7 : 0] V_SYNC_START = `PONG_HEIGHT + 8'd4;
    localparam [7 : 0] V_SYNC_END = V_SYNC_START + 8'd4;
    localparam [7 : 0] V_LAST = V_SYNC_END + 8'd12 - 8'd1;

    wire row_end = pixel_x == H_LAST;

    assign frame_tick = row_end && pixel_y == V_LAST;
    assign video_active = pixel_x < `PONG_WIDTH && pixel_y < `PONG_HEIGHT;
    assign hsync = !(pixel_x >= H_SYNC_START && pixel_x < H_SYNC_END);
    assign vsync = !(pixel_y >= V_SYNC_START && pixel_y < V_SYNC_END);

    always @(posedge clk)
    begin
        if (reset)
        begin
            pixel_x <= 9'd0;
            pixel_y <= 8'd0;
        end
        else if (row_end)
        begin
            pixel_x <= 9'd0;
            pixel_y <= frame_tick ? 8'd0 : pixel_y + 8'd1;
        end
        else
        begin
            pixel_x <= pixel_x + 9'd1;
        end
    end
endmodule
