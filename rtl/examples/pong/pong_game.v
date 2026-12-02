`include "pong_geometry.vh"

module pong_game
    (input wire clk,
     input wire reset,
     input wire frame_tick,
     input wire start,
     input wire left_up,
     input wire left_down,
     input wire right_up,
     input wire right_down,

     output wire [1 : 0] game_state,
     output reg [2 : 0] left_score,
     output reg [2 : 0] right_score,
     output reg [7 : 0] left_paddle_y,
     output reg [7 : 0] right_paddle_y,
     output reg [8 : 0] ball_x,
     output reg [7 : 0] ball_y,
     output reg [7 : 0] bumper_y,
     output reg [6 : 0] game_events);
    localparam [7 : 0] CENTER_Y = `PONG_HEIGHT / 8'd2;
    localparam [8 : 0] CENTER_X = `PONG_WIDTH / 9'd2;
    localparam [8 : 0] LEFT_SERVE_X = CENTER_X - 9'd14;
    localparam [8 : 0] RIGHT_SERVE_X = CENTER_X + 9'd14;
    localparam [2 : 0] MATCH_POINT = 3'd4;

    localparam [7 : 0] PADDLE_MIN_Y = `PONG_PADDLE_HALF;
    localparam [7 : 0] PADDLE_MAX_Y = `PONG_HEIGHT - 8'd1 - `PONG_PADDLE_HALF;
    localparam [7 : 0] PADDLE_SPEED = 8'd3;
    localparam [7 : 0] BUMPER_MIN_Y = 8'd25;
    localparam [7 : 0] BUMPER_MAX_Y = `PONG_HEIGHT - 8'd25;
    localparam [7 : 0] BUMPER_SPEED = 8'd2;

    localparam [8 : 0] BALL_X_RADIUS = {1'b0, `PONG_BALL_RADIUS};
    localparam [8 : 0] BALL_MIN_X = BALL_X_RADIUS;
    localparam [8 : 0] BALL_MAX_X = `PONG_WIDTH - 9'd1 - BALL_X_RADIUS;
    localparam [7 : 0] BALL_MIN_Y = `PONG_BALL_RADIUS;
    localparam [7 : 0] BALL_MAX_Y = `PONG_HEIGHT - 8'd1 - `PONG_BALL_RADIUS;
    localparam [8 : 0] BALL_X_SPEED = 9'd3;

    // Contact planes for the ball center include its radius.
    localparam [8 : 0] LEFT_PADDLE_FACE = `PONG_LEFT_PADDLE_X +
                                          `PONG_PADDLE_WIDTH - 9'd1 +
                                          BALL_X_RADIUS;
    localparam [8 : 0] RIGHT_PADDLE_FACE = `PONG_RIGHT_PADDLE_X - BALL_X_RADIUS;
    localparam [8 : 0] BUMPER_LEFT_FACE = `PONG_BUMPER_X - BALL_X_RADIUS;
    localparam [8 : 0] BUMPER_RIGHT_FACE = `PONG_BUMPER_X + `PONG_BUMPER_WIDTH -
                                           9'd1 + BALL_X_RADIUS;
    localparam [7 : 0] PADDLE_REACH = `PONG_PADDLE_HALF + `PONG_BALL_RADIUS;
    localparam [7 : 0] BUMPER_REACH = `PONG_BUMPER_HALF + `PONG_BALL_RADIUS;

    reg in_play;
    reg match_won;
    reg previous_start;
    reg pending_start;
    reg moving_right;
    reg bumper_down;
    reg signed [2 : 0] ball_dy;

    assign game_state = {match_won, in_play};
    wire start_edge = start && !previous_start;

    function [7 : 0] move_paddle;
        input [7 : 0] paddle_y;
        input up;
        input down;
        begin
            case ({up, down})
                2'b10:
                    move_paddle = paddle_y <= PADDLE_MIN_Y + PADDLE_SPEED
                                      ? PADDLE_MIN_Y
                                      : paddle_y - PADDLE_SPEED;
                2'b01:
                    move_paddle = paddle_y >= PADDLE_MAX_Y - PADDLE_SPEED
                                      ? PADDLE_MAX_Y
                                      : paddle_y + PADDLE_SPEED;
                default:
                    move_paddle = paddle_y;
            endcase
        end
    endfunction

    function
        signed [2 : 0] paddle_rebound;
        input [7 : 0] impact_y;
        input [7 : 0] paddle_y;
        input rising;
        begin
            if (impact_y < paddle_y - 8'd5)
            begin
                paddle_rebound = -3'sd3;
            end
            else if (impact_y > paddle_y + 8'd5)
            begin
                paddle_rebound = 3'sd3;
            end
            else
            begin
                paddle_rebound = rising ? -3'sd1 : 3'sd1;
            end
        end
    endfunction

    wire [7 : 0] next_left_y = move_paddle(left_paddle_y, left_up, left_down);
    wire [7 : 0] next_right_y =
                     move_paddle(right_paddle_y, right_up, right_down);
    wire bumper_turn = bumper_down ? bumper_y >= BUMPER_MAX_Y - BUMPER_SPEED
                                   : bumper_y <= BUMPER_MIN_Y + BUMPER_SPEED;
    wire [7 : 0] next_bumper_y = bumper_down
                                     ? (bumper_turn ? BUMPER_MAX_Y
                                                    : bumper_y + BUMPER_SPEED)
                                     : (bumper_turn ? BUMPER_MIN_Y
                                                    : bumper_y - BUMPER_SPEED);

    wire [8 : 0] projected_x = moving_right ? ball_x + BALL_X_SPEED
                                            : ball_x - BALL_X_SPEED;
    // A ball on a wall already points inward, so its next y is in 0..179.
    wire [7 : 0] projected_y = ball_y + {{5{ball_dy[2]}}, ball_dy};
    wire top_hit = projected_y <= BALL_MIN_Y;
    wire bottom_hit = projected_y >= BALL_MAX_Y;
    wire wall_hit = top_hit || bottom_hit;
    wire [7 : 0] next_ball_y = top_hit
                                   ? BALL_MIN_Y
                                   : (bottom_hit ? BALL_MAX_Y : projected_y);

    // A side is reachable from the three positions immediately in front of it.
    wire near_left_paddle = ball_x > LEFT_PADDLE_FACE &&
                            ball_x <= LEFT_PADDLE_FACE + BALL_X_SPEED;
    wire near_right_paddle = ball_x < RIGHT_PADDLE_FACE &&
                             ball_x >= RIGHT_PADDLE_FACE - BALL_X_SPEED;
    wire near_bumper_left = ball_x < BUMPER_LEFT_FACE &&
                            ball_x >= BUMPER_LEFT_FACE - BALL_X_SPEED;
    wire near_bumper_right = ball_x > BUMPER_RIGHT_FACE &&
                             ball_x <= BUMPER_RIGHT_FACE + BALL_X_SPEED;

    wire left_hit = !moving_right && near_left_paddle &&
                    next_ball_y + PADDLE_REACH >= next_left_y &&
                    next_ball_y <= next_left_y + PADDLE_REACH;
    wire right_hit = moving_right && near_right_paddle &&
                     next_ball_y + PADDLE_REACH >= next_right_y &&
                     next_ball_y <= next_right_y + PADDLE_REACH;
    wire bumper_left_hit = moving_right && near_bumper_left;
    wire bumper_right_hit = !moving_right && near_bumper_right;
    wire bumper_hit = (bumper_left_hit || bumper_right_hit) &&
                      next_ball_y + BUMPER_REACH >= next_bumper_y &&
                      next_ball_y <= next_bumper_y + BUMPER_REACH;

    wire left_scores = projected_x >= BALL_MAX_X;
    wire right_scores = projected_x <= BALL_MIN_X;
    wire point_scored = left_scores || right_scores;
    wire winning_point =
             (left_scores ? left_score : right_score) == MATCH_POINT;

    always @(posedge clk)
    begin
        if (reset)
        begin
            previous_start <= 1'b0;
            pending_start <= 1'b0;
        end
        else
        begin
            previous_start <= start;
            if (frame_tick)
            begin
                pending_start <= 1'b0;
            end
            else if (start_edge)
            begin
                pending_start <= 1'b1;
            end
        end
    end

    wire start_requested = pending_start || start_edge;
    wire restart_match = frame_tick && match_won && start_requested;

    always @(posedge clk)
    begin
        if (reset || restart_match)
        begin
            in_play <= 1'b0;
            match_won <= 1'b0;
            left_score <= 3'd0;
            right_score <= 3'd0;
            left_paddle_y <= CENTER_Y;
            right_paddle_y <= CENTER_Y;
            bumper_y <= CENTER_Y;
            bumper_down <= 1'b1;
            ball_x <= RIGHT_SERVE_X;
            ball_y <= CENTER_Y;
            moving_right <= 1'b1;
            ball_dy <= -3'sd2;
            game_events <= 7'd0;
        end
        else if (frame_tick)
        begin
            left_paddle_y <= next_left_y;
            right_paddle_y <= next_right_y;
            bumper_y <= next_bumper_y;
            bumper_down <= bumper_down ^ bumper_turn;
            game_events <= 7'd0;

            if (in_play)
            begin
                game_events <= {point_scored && winning_point,
                                right_scores,
                                left_scores,
                                bumper_hit,
                                right_hit,
                                left_hit,
                                wall_hit};
                ball_x <= projected_x;
                ball_y <= next_ball_y;

                if (point_scored)
                begin
                    if (left_scores)
                    begin
                        left_score <= left_score + 3'd1;
                    end
                    else
                    begin
                        right_score <= right_score + 3'd1;
                    end
                    in_play <= 1'b0;
                    match_won <= winning_point;
                    // The next serve heads toward the side that missed.
                    ball_x <= moving_right ? RIGHT_SERVE_X : LEFT_SERVE_X;
                    ball_y <= CENTER_Y;
                    ball_dy <= moving_right ? -3'sd2 : 3'sd2;
                end
                else
                begin
                    if (left_hit || right_hit)
                    begin
                        ball_x <=
                            right_hit ? RIGHT_PADDLE_FACE : LEFT_PADDLE_FACE;
                        moving_right <= left_hit;
                        ball_dy <= paddle_rebound(
                            next_ball_y, right_hit ? next_right_y : next_left_y,
                            ball_dy[2]);
                    end
                    else if (bumper_hit)
                    begin
                        ball_x <= bumper_left_hit ? BUMPER_LEFT_FACE
                                                  : BUMPER_RIGHT_FACE;
                        moving_right <= !moving_right;
                    end
                    // Wall contact takes priority for the vertical direction at
                    // a corner.
                    if (wall_hit)
                    begin
                        ball_dy <= -ball_dy;
                    end
                end
            end
            else if (start_requested)
            begin
                in_play <= 1'b1;
            end
        end
    end
endmodule
