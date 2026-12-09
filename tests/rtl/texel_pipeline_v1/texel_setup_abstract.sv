// The standalone setup proof establishes this start/active/done contract
// and the stable read offer while the wrapper preserves the wall context.
module texel_setup
    #(parameter [31 : 0] SRAM_BASE = 32'h10000000, SRAM_MASK = 32'hfff80000)
    (input wire clk, reset,
     input wire start, start_wall, start_clear,
     input wire [31 : 0] start_payload, start_geometry, start_scale,
     input wire [351 : 0] wall_context,
     output reg active,
     output wire done, error,
     output wire read_valid,
     input wire read_ready, read_rsp_valid,
     output wire [31 : 0] read_addr,
     input wire [31 : 0] read_rsp_data,
     output wire pixel_valid, pixel_column,
     input wire pixel_ready, pixel_error,
     output wire [31 : 0] pixel_dest, pixel_count, pixel_pos, pixel_step,
                          pixel_source, pixel_cmap);

    (* anyseq *) reg new_read, new_done, new_error, new_pixel, new_column;
    (* anyseq *) reg [31 : 0] new_address;
    (* anyseq *) reg [191 : 0] new_command;

    reg held;
    reg [31 : 0] retained_addr;
    assign read_valid = !reset && active && (held || new_read);
    assign read_addr = held ? retained_addr : new_address;
    assign done = active && new_done && !read_valid;
    assign error = active && new_error;
    assign pixel_valid = !reset && active && new_pixel;
    assign pixel_column = new_column;
    assign {pixel_dest, pixel_count,  pixel_pos,
            pixel_step, pixel_source, pixel_cmap} = new_command;

    always @(posedge clk)
    begin
        if (reset)
            active <= 0;
        else
            active <= active ? !done : start;

        held <= read_valid && !read_ready;
        if (read_valid && !read_ready)
            retained_addr <= read_addr;
    end
endmodule
