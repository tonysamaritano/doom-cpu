// Two 256-byte colormaps, filled with aligned words from SRAM. One lookup
// may be active at a time. An accepted write with any enabled lane invalidates
// its 256-byte page. The caller supplies the page bits of that write's address.
module texel_colormap_cache
    (input wire clk, reset,
     input wire lookup_valid,
     output wire lookup_ready,
     input wire [31 : 8] lookup_base,
     input wire [7 : 0] lookup_index,
     output wire lookup_rsp_valid,
     input wire lookup_rsp_ready,
     output wire [7 : 0] lookup_rsp_data,
     output wire refill_active,
     output wire read_valid,
     input wire read_ready,
     output wire [31 : 2] read_address,
     input wire read_rsp_valid,
     input wire [31 : 0] read_rsp_data,
     input wire snoop_valid,
     input wire [31 : 8] snoop_base,
     input wire [3 : 0] snoop_mask);
    localparam [1 : 0] IDLE = 2'd0, FILL_REQUEST = 2'd1, FILL_RESPONSE = 2'd2;
    reg [1 : 0] state;
    reg rsp_pending;
    reg [1 : 0] line_valid;
    reg [31 : 8] line_base[0 : 1];
    reg mru_way;
    reg response_from_bank, response_way;
    reg [1 : 0] response_lane;
    reg [7 : 0] refill_byte;

    reg [31 : 8] refill_base;
    reg [7 : 0] refill_lookup_index;
    reg [5 : 0] refill_word;
    reg refill_way, refill_dirty;

    wire write_snoop = snoop_valid && (|snoop_mask);
    wire [1 : 0] invalidated = {write_snoop && snoop_base == line_base[1],
                                write_snoop && snoop_base == line_base[0]};
    wire [1 : 0] available = line_valid & ~invalidated;
    wire hit0 = available[0] && lookup_base == line_base[0];
    wire hit1 = available[1] && lookup_base == line_base[1];
    wire victim = available[0] && (!available[1] || !mru_way);
    wire refill_snooped = write_snoop && snoop_base == refill_base;

    // A selected color is held through backpressure, even if its map is
    // subsequently snooped. A consuming lookup can be replaced on this edge.
    assign lookup_ready =
               !reset && state == IDLE && (!rsp_pending || lookup_rsp_ready);
    assign lookup_rsp_valid = !reset && rsp_pending;
    assign refill_active = state != IDLE;
    assign read_valid = !reset && state == FILL_REQUEST;
    assign read_address = {refill_base, refill_word};

    wire accept_lookup = lookup_valid && lookup_ready;
    wire refill_write = !reset && state == FILL_RESPONSE && read_rsp_valid &&
                        !(refill_dirty || refill_snooped);
    wire [1 : 0] hit = {hit1, hit0};
    wire [31 : 0] bank_data[0 : 1];
    genvar way;
    generate
        for (way = 0; way < 2; way = way + 1)
        begin : banks
            wire read_hit = accept_lookup && hit[way];
            wire write_way = refill_write && refill_way == way;
            texel_colormap_bank bank(.clk(clk),
                                     .enable(read_hit || write_way),
                                     .write(write_way),
                                     .addr(write_way ? refill_word
                                                     : lookup_index[7 : 2]),
                                     .din(read_rsp_data),
                                     .dout(bank_data[way]));
        end
    endgenerate
    wire [31 : 0] response_word = bank_data[response_way];
    assign lookup_rsp_data = response_from_bank
                                 ? response_word[8 * response_lane +: 8]
                                 : refill_byte;

    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            rsp_pending <= 0;
            line_valid <= 0;
            line_base[0] <= 0;
            line_base[1] <= 0;
            mru_way <= 0;
            refill_base <= 0;
            refill_lookup_index <= 0;
            refill_word <= 0;
            refill_way <= 0;
            refill_dirty <= 0;
            response_from_bank <= 0;
            response_way <= 0;
            response_lane <= 0;
            refill_byte <= 0;
        end
        else
        begin
            line_valid <= available;
            if (lookup_rsp_ready)
                rsp_pending <= 0;
            if (refill_snooped &&
                (state == FILL_REQUEST || state == FILL_RESPONSE))
                refill_dirty <= 1'b1;
            case (state)
                IDLE:
                    if (accept_lookup)
                    begin
                        if (hit0 || hit1)
                        begin
                            response_from_bank <= 1;
                            response_way <= hit1;
                            response_lane <= lookup_index[1 : 0];
                            mru_way <= hit1;
                            rsp_pending <= 1;
                        end
                        else
                        begin
                            response_from_bank <= 0;
                            line_valid <= available & ~(2'b01 << victim);
                            refill_base <= lookup_base;
                            refill_lookup_index <= lookup_index;
                            refill_word <= 0;
                            refill_way <= victim;
                            refill_dirty <= 0;
                            state <= FILL_REQUEST;
                        end
                    end
                FILL_REQUEST:
                    // Hold an offered read through a snoop until SRAM accepts
                    // it. Restart after draining its reply.
                    if (read_ready)
                        state <= FILL_RESPONSE;
                FILL_RESPONSE:
                    if (read_rsp_valid)
                    begin
                        if (refill_dirty || refill_snooped)
                        begin
                            refill_word <= 0;
                            refill_dirty <= 0;
                            state <= FILL_REQUEST;
                        end
                        else
                        begin
                            if (refill_word == refill_lookup_index[7 : 2])
                                refill_byte <= read_rsp_data
                                    [8 * refill_lookup_index[1 : 0] +: 8];
                            if (&refill_word)
                            begin
                                line_valid <= available | (2'b01 << refill_way);
                                line_base[refill_way] <= refill_base;
                                mru_way <= refill_way;
                                rsp_pending <= 1;
                                state <= IDLE;
                            end
                            else
                            begin
                                refill_word <= refill_word + 1'b1;
                                state <= FILL_REQUEST;
                            end
                        end
                    end
                default /* Defensive recovery for invalid cache state encoding. */:
                    state <= IDLE;
            endcase
        end
    end
`ifdef TEXEL_PIPELINE_FORMAL
`include "texel_cache_ownership.svh"
`endif
endmodule
