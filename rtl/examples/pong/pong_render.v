`include "pong_geometry.vh"

module pong_render
    (input wire [8 : 0] pixel_x,
     input wire [7 : 0] pixel_y,
     input wire video_active,
     input wire [1 : 0] game_state,
     input wire [2 : 0] left_score,
     input wire [2 : 0] right_score,
     input wire [7 : 0] left_paddle_y,
     input wire [7 : 0] right_paddle_y,
     input wire [8 : 0] ball_x,
     input wire [7 : 0] ball_y,
     input wire [7 : 0] bumper_y,
     output reg [7 : 0] red,
     output reg [7 : 0] green,
     output reg [7 : 0] blue);
    localparam [23 : 0] LEFT_COLOR = 24'h57e8b5;
    localparam [23 : 0] RIGHT_COLOR = 24'h63b7ff;
    localparam [23 : 0] BUMPER_COLOR = 24'hffbb68;
    localparam [23 : 0] PIP_EMPTY = 24'h263545;
    localparam [8 : 0] BALL_X_RADIUS = {1'b0, `PONG_BALL_RADIUS};

    wire left_paddle_pixel =
             pixel_x >= `PONG_LEFT_PADDLE_X &&
             pixel_x < `PONG_LEFT_PADDLE_X + `PONG_PADDLE_WIDTH &&
             pixel_y >= left_paddle_y - `PONG_PADDLE_HALF &&
             pixel_y <= left_paddle_y + `PONG_PADDLE_HALF;
    wire right_paddle_pixel =
             pixel_x >= `PONG_RIGHT_PADDLE_X &&
             pixel_x < `PONG_RIGHT_PADDLE_X + `PONG_PADDLE_WIDTH &&
             pixel_y >= right_paddle_y - `PONG_PADDLE_HALF &&
             pixel_y <= right_paddle_y + `PONG_PADDLE_HALF;
    wire bumper_pixel = pixel_x >= `PONG_BUMPER_X &&
                        pixel_x < `PONG_BUMPER_X + `PONG_BUMPER_WIDTH &&
                        pixel_y >= bumper_y - `PONG_BUMPER_HALF &&
                        pixel_y <= bumper_y + `PONG_BUMPER_HALF;
    wire ball_pixel = game_state != `PONG_GAME_OVER &&
                      pixel_x >= ball_x - BALL_X_RADIUS &&
                      pixel_x <= ball_x + BALL_X_RADIUS &&
                      pixel_y >= ball_y - `PONG_BALL_RADIUS &&
                      pixel_y <= ball_y + `PONG_BALL_RADIUS;

    wire score_row = pixel_y >= 8'd8 && pixel_y < 8'd12;
    wire pip_pixel = score_row && pixel_x[2 : 0] < 3'd5;
    wire [5 : 0] score_column = pixel_x[8 : 3];
    wire left_pip = pip_pixel && score_column >= 6'd13 && score_column < 6'd18;
    wire right_pip = pip_pixel && score_column >= 6'd22 && score_column < 6'd27;
    wire status_pixel = score_row && pixel_x >= 9'd156 && pixel_x < 9'd164;

    always @*
    begin
        if (!video_active)
        begin
            {red, green, blue} = 24'h000000;
        end
        else if (ball_pixel)
        begin
            {red, green, blue} = 24'hfff1d6;
        end
        else if (left_paddle_pixel)
        begin
            {red, green, blue} = LEFT_COLOR;
        end
        else if (right_paddle_pixel)
        begin
            {red, green, blue} = RIGHT_COLOR;
        end
        else if (bumper_pixel)
        begin
            {red, green, blue} = BUMPER_COLOR;
        end
        else if (left_pip)
        begin
            {red, green, blue} = 6'd17 - score_column < {3'b000, left_score}
                                     ? LEFT_COLOR
                                     : PIP_EMPTY;
        end
        else if (right_pip)
        begin
            {red, green, blue} = score_column - 6'd22 < {3'b000, right_score}
                                     ? RIGHT_COLOR
                                     : PIP_EMPTY;
        end
        else if (status_pixel)
        begin
            case (game_state)
                `PONG_READY:
                    {red, green, blue} = BUMPER_COLOR;
                `PONG_PLAYING:
                    {red, green, blue} = LEFT_COLOR;
                default:
                    {red, green, blue} =
                        left_score > right_score ? LEFT_COLOR : RIGHT_COLOR;
            endcase
        end
        else if (pixel_y == 8'd0 || pixel_y == `PONG_HEIGHT - 8'd1)
        begin
            {red, green, blue} = 24'h415970;
        end
        else if (pixel_x >= 9'd159 && pixel_x < 9'd161 && pixel_y >= 8'd18 &&
                 !pixel_y[2])
        begin
            {red, green, blue} = 24'h2a4150;
        end
        else if (pixel_x < 9'd8)
        begin
            {red, green, blue} = 24'h172935;
        end
        else if (pixel_x >= `PONG_WIDTH - 9'd8)
        begin
            {red, green, blue} = 24'h1a263d;
        end
        else
        begin
            {red, green, blue} = pixel_y[3] ? 24'h121d27 : 24'h101922;
        end
    end
endmodule
