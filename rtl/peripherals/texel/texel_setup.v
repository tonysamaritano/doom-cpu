`include "texel_pipeline_v1_regs.vh"

// Compute pixel commands from clipped opaque walls and regular visplanes.
module texel_setup
    #(parameter [31 : 0] SRAM_BASE = 32'h10000000, SRAM_MASK = 32'hfff80000)
    (input wire clk, reset,
     input wire start, start_wall, start_clear,
     input wire [31 : 0] start_payload, start_geometry, start_scale,
     input wire [351 : 0] wall_context,
     output wire active, done, error,
     output wire read_valid,
     input wire read_ready, read_rsp_valid,
     output reg [31 : 0] read_addr,
     input wire [31 : 0] read_rsp_data,
     output wire pixel_valid, pixel_column,
     input wire pixel_ready, pixel_error,
     output reg [31 : 0] pixel_dest, pixel_count, pixel_pos, pixel_step,
                         pixel_source, pixel_cmap);

    localparam [4 : 0] IDLE = 0, FAIL = 1, CLEAR = 2, PLANE_DESCRIPTOR = 3,
                       PLANE_VALIDATE = 4, PLANE_SCAN = 5, PLANE_EDGES = 6,
                       PLANE_ROW = 7, PLANE_SLOPE = 8, PLANE_DISTANCE = 9,
                       PLANE_XSTEP = 10, PLANE_YSTEP = 11, PLANE_DISTSCALE = 12,
                       PLANE_ANGLE = 13, PLANE_COS = 14, PLANE_SIN = 15,
                       PLANE_LIGHT = 16, PLANE_PIXEL = 17, WALL_VALIDATE = 18,
                       WALL_ANGLE = 19, WALL_TANGENT = 20, WALL_TEXCOL = 21,
                       WALL_DIRECTORY = 22, WALL_LIGHT = 23, WALL_POSITION = 24,
                       WALL_PIXEL = 25;
    localparam [8 : 0] WIDTH = `TEXEL_PIPELINE_V1_WIDTH;
    localparam [7 : 0] HEIGHT = `TEXEL_PIPELINE_V1_HEIGHT;
    localparam [31 : 0] FRAME_LAST = `TEXEL_PIPELINE_V1_WIDTH *
                                         `TEXEL_PIPELINE_V1_HEIGHT -
                                     1;
    localparam [31 : 0] SRAM_LAST = SRAM_BASE | ~SRAM_MASK;

    function in_sram;
        input [31 : 0] address, last_offset;
        reg [32 : 0] last;
        begin
            last = {1'b0, address} + {1'b0, last_offset};
            in_sram = address >= SRAM_BASE && last <= {1'b0, SRAM_LAST};
        end
    endfunction

    function word_array;
        input [31 : 0] address, last_offset;
        begin
            word_array = address[1 : 0] == 0 && in_sram(address, last_offset);
        end
    endfunction

    function [31 : 0] pack_uv;
        input [31 : 0] u, v;
        begin
            pack_uv = {u[21 : 6], v[21 : 6]};
        end
    endfunction

    function [31 : 0] raster_offset;
        input [7 : 0] y;
        input [8 : 0] x;
        begin
            raster_offset = {16'b0, y, 8'b0} + {18'b0, y, 6'b0} + {23'b0, x};
        end
    endfunction

    reg [4 : 0] state;
    reg reading;
    reg read_offer;
    assign active = state != IDLE;
    assign read_valid = !reset && read_offer && !reading;
    wire read_accepted = read_valid && read_ready;
    wire read_completed = reading && read_rsp_valid;

    reg [31 : 0] descriptor_addr;
    reg [3 : 0] descriptor_index;
    reg [31 : 0] descriptor[0 : `TEXEL_PIPELINE_V1_PLANE_WORDS - 1];

    wire [31 : 0] plane_framebuffer =
                      descriptor[`TEXEL_PIPELINE_V1_PLANE_FRAMEBUFFER];
    wire [31 : 0] plane_source = descriptor[`TEXEL_PIPELINE_V1_PLANE_SOURCE];
    wire [31 : 0] plane_top = descriptor[`TEXEL_PIPELINE_V1_PLANE_TOP];
    wire [31 : 0] plane_bottom = descriptor[`TEXEL_PIPELINE_V1_PLANE_BOTTOM];
    wire [31 : 0] plane_range = descriptor[`TEXEL_PIPELINE_V1_PLANE_RANGE];
    wire [31 : 0] plane_height = descriptor[`TEXEL_PIPELINE_V1_PLANE_HEIGHT];
    wire [31 : 0] plane_viewx = descriptor[`TEXEL_PIPELINE_V1_PLANE_VIEWX];
    wire [31 : 0] plane_viewy = descriptor[`TEXEL_PIPELINE_V1_PLANE_VIEWY];
    wire [31 : 0] plane_viewangle =
                      descriptor[`TEXEL_PIPELINE_V1_PLANE_VIEWANGLE];
    wire [31 : 0] plane_basexscale =
                      descriptor[`TEXEL_PIPELINE_V1_PLANE_BASEXSCALE];
    wire [31 : 0] plane_baseyscale =
                      descriptor[`TEXEL_PIPELINE_V1_PLANE_BASEYSCALE];
    wire [31 : 0] plane_yslope = descriptor[`TEXEL_PIPELINE_V1_PLANE_YSLOPE];
    wire [31 : 0] plane_distscale =
                      descriptor[`TEXEL_PIPELINE_V1_PLANE_DISTSCALE];
    wire [31 : 0] plane_xtoviewangle =
                      descriptor[`TEXEL_PIPELINE_V1_PLANE_XTOVIEWANGLE];
    wire [31 : 0] plane_finesine =
                      descriptor[`TEXEL_PIPELINE_V1_PLANE_FINESINE];
    wire [31 : 0] plane_light = descriptor[`TEXEL_PIPELINE_V1_PLANE_LIGHT];
    wire [8 : 0] plane_minx = plane_range[8 : 0];
    wire [8 : 0] plane_maxx = plane_range[17 : 9];
    wire fixed_light = plane_light[0];
    wire light_valid = fixed_light
                           ? plane_light[7 : 1] == 0 &&
                                 in_sram({plane_light[31 : 1], 1'b0}, 255)
                           : word_array(plane_light, 511);

    // Only the submitted columns of each bounds array must lie in SRAM.
    wire [32 : 0] first_top = {1'b0, plane_top} + {24'b0, plane_minx};
    wire [32 : 0] first_bottom = {1'b0, plane_bottom} + {24'b0, plane_minx};
    wire [32 : 0] last_top = {1'b0, plane_top} + {24'b0, plane_maxx};
    wire [32 : 0] last_bottom = {1'b0, plane_bottom} + {24'b0, plane_maxx};
    wire valid_plane =
             plane_range[31 : 18] == 0 && plane_minx <= plane_maxx &&
             plane_maxx < WIDTH && in_sram(plane_framebuffer, FRAME_LAST) &&
             in_sram(plane_source, 4095) && first_top >= {1'b0, SRAM_BASE} &&
             first_bottom >= {1'b0, SRAM_BASE} &&
             last_top <= {1'b0, SRAM_LAST} &&
             last_bottom <= {1'b0, SRAM_LAST} &&
             word_array(plane_yslope, 799) &&
             word_array(plane_distscale, 1279) &&
             word_array(plane_xtoviewangle, 1279) &&
             word_array(plane_finesine, 40959) && light_valid;

    reg [8 : 0] scan_x;
    reg [7 : 0] previous_top, previous_bottom, next_top, next_bottom;
    reg [7 : 0] scanned_top, scanned_bottom;
    reg cached_top, cached_bottom;
    reg [29 : 0] cached_top_addr, cached_bottom_addr;
    reg [31 : 0] top_word, bottom_word;
    wire [31 : 0] scan_top_addr = plane_top + {23'b0, scan_x};
    wire [31 : 0] scan_bottom_addr = plane_bottom + {23'b0, scan_x};
    wire top_hit = cached_top && cached_top_addr == scan_top_addr[31 : 2];
    wire bottom_hit =
             cached_bottom && cached_bottom_addr == scan_bottom_addr[31 : 2];
    wire scan_end = scan_x > plane_maxx;
    wire [7 : 0] scan_top =
                     scan_end ? 8'hff : top_word[8 * scan_top_addr[1 : 0] +: 8];
    wire [7 : 0] scan_bottom =
                     scan_end ? 8'b0
                              : bottom_word[8 * scan_bottom_addr[1 : 0] +: 8];
    wire close_top = previous_top < next_top && previous_top <= previous_bottom;
    wire close_bottom =
             previous_bottom > next_bottom && previous_bottom >= previous_top;
    wire open_top = next_top < previous_top && next_top <= next_bottom;
    wire open_bottom = next_bottom > previous_bottom && next_bottom >= next_top;
    wire edge_complete =
             !(close_top || close_bottom || open_top || open_bottom);
    reg [8 : 0] starts[0 : HEIGHT - 1];

    // Row keys clear at the start of every view. Arithmetic values remain.
    reg [HEIGHT - 1 : 0] row_keys_valid, row_values_valid;
    wire [95 : 0] row;
    reg [7 : 0] span_y;
    reg [8 : 0] span_left;
    reg [31 : 0] distance, xstep, span_step, length, xfrac, yfrac, span_cmap;
    wire [6 : 0] plane_light_index =
                     distance[31 : 20] > 127 ? 7'd127 : distance[26 : 20];
    wire [31 : 0] row_height = row_keys_valid[span_y] ? row[95 : 64] : 32'b0;

    reg [31 : 0] payload, geometry, scale, texture_column, wall_cmap, wall_pos;
    reg [31 : 0] wall_source, math_word;
    reg [12 : 0] angle;
    wire [13 : 0] sine_cos_index = {1'b0, angle} + 14'd2048;
    wire [8 : 0] wall_x = geometry[8 : 0];
    wire [7 : 0] wall_low = geometry[16 : 9];
    wire [7 : 0] wall_high = geometry[24 : 17];
    wire [1 : 0] wall_tier = geometry[26 : 25];
    wire wall_resident = geometry[27];
    wire [3 : 0] directory_bits = geometry[31 : 28];
    wire [15 : 0] column_mask = (16'd1 << directory_bits) - 1'b1;
    wire [15 : 0] directory_index = texture_column[31 : 16] & column_mask;
    wire [31 : 0] directory_last = (32'd4 << directory_bits) - 1'b1;
    wire [31 : 0] wall_framebuffer = wall_context[31 : 0];
    wire [31 : 0] wall_centery = wall_context[63 : 32];
    wire [31 : 0] wall_xtoviewangle = wall_context[95 : 64];
    wire [31 : 0] wall_finetangent = wall_context[127 : 96];
    wire [31 : 0] wall_offset = wall_context[159 : 128];
    wire [31 : 0] wall_distance = wall_context[191 : 160];
    wire [31 : 0] wall_centerangle = wall_context[223 : 192];
    wire [31 : 0] wall_lights = wall_context[255 : 224];
    reg [31 : 0] wall_texturemid;
    wire [31 : 0] table_angle =
                      read_rsp_data + (state == WALL_ANGLE ? wall_centerangle
                                                           : plane_viewangle);
    wire [5 : 0] wall_light_index =
                     scale[31 : 12] > 47 ? 6'd47 : scale[17 : 12];
    wire valid_wall =
             wall_x < WIDTH && wall_low <= wall_high && wall_high < HEIGHT &&
             wall_tier != 0 && scale != 0 && wall_centery < {24'b0, HEIGHT} &&
             in_sram(wall_framebuffer, FRAME_LAST) &&
             word_array(wall_lights, 191) &&
             (wall_resident ? word_array(payload, directory_last) &&
                                  word_array(wall_xtoviewangle, 1279) &&
                                  word_array(wall_finetangent, 16383)
                            : in_sram(payload, 127));

    // Two restoring division steps per edge, skipping leading zero quotient
    // bytes. Table reads overlap the division, and equal scales share it.
    reg [31 : 0] divisor, remainder, reciprocal;
    reg [4 : 0] divide_steps;
    wire [32 : 0] divide_first = {remainder, 1'b1} - {1'b0, divisor};
    wire [31 : 0] half_remainder = divide_first[32] ? {remainder[30 : 0], 1'b1}
                                                    : divide_first[31 : 0];
    wire [32 : 0] divide_second = {half_remainder, 1'b1} - {1'b0, divisor};
    always @(posedge clk)
    begin
        if (reset)
        begin
            divisor <= 0;
            remainder <= 0;
            reciprocal <= 0;
            divide_steps <= 0;
        end
        else if (state == WALL_VALIDATE && valid_wall && scale != divisor)
        begin
            divisor <= scale;
            reciprocal <= 0;
            if (scale > 32'h00ffffff)
            begin
                remainder <= 32'h00ffffff;
                divide_steps <= 4;
            end
            else if (scale > 32'h0000ffff)
            begin
                remainder <= 32'h0000ffff;
                divide_steps <= 8;
            end
            else if (scale > 32'h000000ff)
            begin
                remainder <= 32'h000000ff;
                divide_steps <= 12;
            end
            else
            begin
                remainder <= 0;
                divide_steps <= 16;
            end
        end
        else if (divide_steps != 0)
        begin
            remainder <= divide_second[32] ? {half_remainder[30 : 0], 1'b1}
                                           : divide_second[31 : 0];
            reciprocal <=
                {reciprocal[29 : 0], !divide_first[32], !divide_second[32]};
            divide_steps <= divide_steps - 1'b1;
        end
    end

    reg signed [31 : 0] mul_lhs, mul_rhs;
    wire signed [63 : 0] product = mul_lhs * mul_rhs;
    wire [31 : 0] fixed_product = product[47 : 16];

    // Reuse the same synchronous 64-by-32 cells as the colormap cache.
    // A scan edge reads all three row words. The cache updates them after
    // finishing the distance and step arithmetic for a key miss.
    wire read_row = state == PLANE_EDGES && (close_top || close_bottom);
    wire write_row = state == PLANE_YSTEP;
    wire [7 : 0] edge_y = close_top ? previous_top : previous_bottom;
    wire [7 : 0] row_address = write_row ? span_y : edge_y;
    wire [95 : 0] row_input = {plane_height, distance,
                               pack_uv(xstep, fixed_product)};
    wire [95 : 0] row_output[0 : 3];
    assign row = row_output[span_y[7 : 6]];

    genvar row_bank, row_word;
    generate
        for (row_bank = 0; row_bank < 4; row_bank = row_bank + 1)
        begin : row_banks
            wire enable = !reset && (read_row || write_row) &&
                          row_address[7 : 6] == row_bank[1 : 0];
            for (row_word = 0; row_word < 3; row_word = row_word + 1)
            begin : words
                texel_colormap_bank
                    bank(.clk(clk),
                         .enable(enable),
                         .write(write_row),
                         .addr(row_address[5 : 0]),
                         .din(row_input[32 * row_word +: 32]),
                         .dout(row_output[row_bank][32 * row_word +: 32]));
            end
        end
    endgenerate

    always @*
    begin
        mul_lhs = 0;
        mul_rhs = 0;
        case (state)
            PLANE_DISTANCE: begin
                mul_lhs = $signed(plane_height);
                mul_rhs = $signed(math_word);
            end
            PLANE_XSTEP, PLANE_YSTEP, PLANE_ANGLE: begin
                mul_lhs = $signed(distance);
                case (state)
                    PLANE_XSTEP:
                        mul_rhs = $signed(plane_basexscale);
                    PLANE_YSTEP:
                        mul_rhs = $signed(plane_baseyscale);
                    default:
                        mul_rhs = $signed(math_word);
                endcase
            end
            PLANE_SIN, PLANE_LIGHT: begin
                mul_lhs = $signed(length);
                mul_rhs = $signed(math_word);
            end
            WALL_TEXCOL: begin
                mul_lhs = $signed(wall_distance);
                mul_rhs = $signed(math_word);
            end
            WALL_POSITION: begin
                mul_lhs = $signed({24'b0, wall_low}) - $signed(wall_centery);
                mul_rhs = $signed(reciprocal);
            end
            default:
                ;
        endcase
    end

    always @*
    begin
        case (wall_tier)
            2'd1:
                wall_texturemid = wall_context[287 : 256];
            2'd2:
                wall_texturemid = wall_context[319 : 288];
            default:
                wall_texturemid = wall_context[351 : 320];
        endcase
    end

    always @*
    begin
        read_offer = 1;
        read_addr = 0;
        case (state)
            PLANE_DESCRIPTOR:
                read_addr = descriptor_addr + {26'b0, descriptor_index, 2'b0};
            PLANE_SCAN: begin
                read_offer = !scan_end && (!top_hit || !bottom_hit);
                read_addr = !top_hit ? {scan_top_addr[31 : 2], 2'b0}
                                     : {scan_bottom_addr[31 : 2], 2'b0};
            end
            PLANE_SLOPE:
                read_addr = plane_yslope + {22'b0, span_y, 2'b0};
            PLANE_DISTSCALE:
                read_addr = plane_distscale + {21'b0, span_left, 2'b0};
            PLANE_ANGLE:
                read_addr = plane_xtoviewangle + {21'b0, span_left, 2'b0};
            PLANE_COS:
                read_addr = plane_finesine + {16'b0, sine_cos_index, 2'b0};
            PLANE_SIN:
                read_addr = plane_finesine + {17'b0, angle, 2'b0};
            PLANE_LIGHT: begin
                read_offer = !fixed_light;
                read_addr = plane_light + {23'b0, plane_light_index, 2'b0};
            end
            WALL_ANGLE:
                read_addr = wall_xtoviewangle + {21'b0, wall_x, 2'b0};
            WALL_TANGENT:
                read_addr = wall_finetangent + {17'b0, angle, 2'b0};
            WALL_DIRECTORY:
                read_addr = payload + {14'b0, directory_index, 2'b0};
            WALL_LIGHT:
                read_addr = wall_lights + {24'b0, wall_light_index, 2'b0};
            default:
                read_offer = 0;
        endcase
    end

    assign pixel_column = state == WALL_PIXEL;
    assign pixel_valid = !reset && (state == PLANE_PIXEL || pixel_column);
    wire pixel_accepted = pixel_valid && pixel_ready;
    assign error = state == FAIL;
    assign done = (state == PLANE_EDGES && edge_complete && scan_end) ||
                  (pixel_accepted && (pixel_column || pixel_error)) ||
                  state == CLEAR || error;

    always @*
    begin
        if (pixel_column)
        begin
            pixel_dest = wall_framebuffer + raster_offset(wall_low, wall_x);
            pixel_count = {24'b0, wall_high} - {24'b0, wall_low};
            pixel_pos = wall_pos;
            pixel_step = reciprocal;
            pixel_source = wall_source;
            pixel_cmap = wall_cmap;
        end
        else
        begin
            pixel_dest = plane_framebuffer + raster_offset(span_y, span_left);
            pixel_count = {23'b0, scan_x} - {23'b0, span_left} - 1'b1;
            pixel_pos = pack_uv(xfrac, yfrac);
            pixel_step = span_step;
            pixel_source = plane_source;
            pixel_cmap = span_cmap;
        end
    end

    always @(posedge clk)
    begin
        if (reset)
            reading <= 0;
        else if (read_accepted || read_completed)
            reading <= read_accepted;
    end

    always @(posedge clk)
    begin
        if (reset)
            state <= IDLE;
        else
        begin
            case (state)
                IDLE:
                    if (start)
                    begin
                        if (start_wall)
                            state <= WALL_VALIDATE;
                        else if (start_clear)
                            state <= CLEAR;
                        else
                            state <= PLANE_DESCRIPTOR;
                    end
                FAIL, CLEAR:
                    state <= IDLE;
                PLANE_DESCRIPTOR:
                    if (read_completed && descriptor_index == 4'd15)
                        state <= PLANE_VALIDATE;
                PLANE_VALIDATE:
                    state <= valid_plane ? PLANE_SCAN : FAIL;
                PLANE_SCAN:
                    if (scan_end || (top_hit && bottom_hit))
                        state <=
                            scan_top <= scan_bottom && scan_bottom >= HEIGHT
                                ? FAIL
                                : PLANE_EDGES;
                PLANE_EDGES:
                    if (close_top || close_bottom)
                        state <= PLANE_ROW;
                    else if (edge_complete)
                        state <= scan_end ? IDLE : PLANE_SCAN;
                PLANE_ROW:
                    state <= row_height == plane_height ? PLANE_DISTSCALE
                                                        : PLANE_SLOPE;
                PLANE_SLOPE:
                    if (read_completed)
                        state <= PLANE_DISTANCE;
                PLANE_DISTANCE:
                    state <= PLANE_XSTEP;
                PLANE_XSTEP:
                    state <= PLANE_YSTEP;
                PLANE_YSTEP:
                    state <= PLANE_DISTSCALE;
                PLANE_DISTSCALE:
                    if (read_completed)
                        state <= PLANE_ANGLE;
                PLANE_ANGLE:
                    if (read_completed)
                        state <= PLANE_COS;
                PLANE_COS:
                    if (read_completed)
                        state <= PLANE_SIN;
                PLANE_SIN:
                    if (read_completed)
                        state <= PLANE_LIGHT;
                PLANE_LIGHT:
                    if (fixed_light || read_completed)
                        state <= PLANE_PIXEL;
                PLANE_PIXEL:
                    if (pixel_accepted)
                        state <= pixel_error ? IDLE : PLANE_EDGES;
                WALL_VALIDATE:
                    if (!valid_wall)
                        state <= FAIL;
                    else
                        state <= wall_resident ? WALL_ANGLE : WALL_LIGHT;
                WALL_ANGLE:
                    if (read_completed)
                        state <= table_angle[31] ? FAIL : WALL_TANGENT;
                WALL_TANGENT:
                    if (read_completed)
                        state <= WALL_TEXCOL;
                WALL_TEXCOL:
                    state <= WALL_DIRECTORY;
                WALL_DIRECTORY:
                    if (read_completed)
                        state <=
                            in_sram(read_rsp_data, 127) ? WALL_LIGHT : FAIL;
                WALL_LIGHT:
                    if (read_completed)
                        state <= WALL_POSITION;
                WALL_POSITION:
                    if (divide_steps == 0)
                        state <= WALL_PIXEL;
                WALL_PIXEL:
                    if (pixel_accepted)
                        state <= IDLE;
                default /* Invalid setup state recovery. */:
                    state <= IDLE;
            endcase
        end
    end

    // Datapath registers are written before use. Only state and validity
    // require reset, leaving the row memories free of bulk reset logic.
    always @(posedge clk)
    begin
        if (start && !start_wall && !start_clear)
        begin
            descriptor_addr <= start_payload;
            descriptor_index <= 0;
        end
        else if (state == PLANE_DESCRIPTOR && read_completed)
        begin
            descriptor[descriptor_index] <= read_rsp_data;
            descriptor_index <= descriptor_index + 1'b1;
        end

        if (start && start_wall)
        begin
            payload <= start_payload;
            geometry <= start_geometry;
            scale <= start_scale;
            wall_source <= start_payload;
        end
        if (state == WALL_DIRECTORY && read_completed)
            wall_source <= read_rsp_data;

        if (state == PLANE_VALIDATE)
        begin
            scan_x <= plane_minx;
            previous_top <= 8'hff;
            previous_bottom <= 0;
            cached_top <= 0;
            cached_bottom <= 0;
        end
        else if (state == PLANE_SCAN)
        begin
            if (scan_end || (top_hit && bottom_hit))
            begin
                next_top <= scan_top;
                next_bottom <= scan_bottom;
                scanned_top <= scan_top;
                scanned_bottom <= scan_bottom;
            end
            else if (read_completed)
            begin
                if (!top_hit)
                begin
                    cached_top <= 1;
                    cached_top_addr <= scan_top_addr[31 : 2];
                    top_word <= read_rsp_data;
                end
                else
                begin
                    cached_bottom <= 1;
                    cached_bottom_addr <= scan_bottom_addr[31 : 2];
                    bottom_word <= read_rsp_data;
                end
            end
        end
        else if (state == PLANE_EDGES)
        begin
            if (close_top || close_bottom)
            begin
                span_y <= edge_y;
                span_left <= starts[edge_y];
                if (close_top)
                    previous_top <= previous_top + 1'b1;
                else
                    previous_bottom <= previous_bottom - 1'b1;
            end
            else if (open_top)
            begin
                starts[next_top] <= scan_x;
                next_top <= next_top + 1'b1;
            end
            else if (open_bottom)
            begin
                starts[next_bottom] <= scan_x;
                next_bottom <= next_bottom - 1'b1;
            end
            else
            begin
                previous_top <= scanned_top;
                previous_bottom <= scanned_bottom;
                scan_x <= scan_x + 1'b1;
            end
        end

        if (read_completed)
        begin
            case (state)
                PLANE_SLOPE, PLANE_DISTSCALE, PLANE_COS, PLANE_SIN,
                    WALL_TANGENT:
                    math_word <= read_rsp_data;
                PLANE_ANGLE, WALL_ANGLE:
                    angle <= table_angle[31 : 19];
                WALL_LIGHT:
                    wall_cmap <= read_rsp_data;
                default:
                    ;
            endcase
        end

        case (state)
            PLANE_ROW: begin
                distance <= row_values_valid[span_y] ? row[63 : 32] : 32'b0;
                span_step <= row_values_valid[span_y] ? row[31 : 0] : 32'b0;
            end
            PLANE_DISTANCE:
                distance <= fixed_product;
            PLANE_XSTEP:
                xstep <= fixed_product;
            PLANE_YSTEP: begin
                span_step <= pack_uv(xstep, fixed_product);
            end
            PLANE_ANGLE:
                length <= fixed_product;
            PLANE_SIN:
                xfrac <= plane_viewx + fixed_product;
            PLANE_LIGHT: begin
                yfrac <= -plane_viewy - fixed_product;
                span_cmap <=
                    fixed_light ? {plane_light[31 : 1], 1'b0} : read_rsp_data;
            end
            WALL_TEXCOL:
                texture_column <= wall_offset - fixed_product;
            WALL_POSITION:
                if (divide_steps == 0)
                    wall_pos <= wall_texturemid + product[31 : 0];
            default:
                ;
        endcase
    end

    always @(posedge clk)
    begin
        if (reset || state == CLEAR)
            row_keys_valid <= 0;
        else if (state == PLANE_YSTEP)
            row_keys_valid[span_y] <= 1;
        if (reset)
            row_values_valid <= 0;
        else if (state == PLANE_YSTEP)
            row_values_valid[span_y] <= 1;
    end

`ifdef TEXEL_PIPELINE_V1_FORMAL
`include "texel_setup_properties.svh"
`endif
endmodule
