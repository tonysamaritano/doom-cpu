// An arbitrary payload bit represents every bit of every accepted command.
// The reference FIFO shifts on removal; it has no circular read/write pointer.
localparam FORMAL_PACKET_BITS = 1 + 5 * 32 + 24;
(* anyconst *) reg [$clog2(FORMAL_PACKET_BITS) - 1 : 0] watched_bit;
wire [FORMAL_PACKET_BITS - 1 : 0] submitted_packet = {column_go,
                                                      shadow_dest,
                                                      shadow_count,
                                                      shadow_pos,
                                                      shadow_step,
                                                      shadow_source,
                                                      mmio_req_data[31 : 8]};
wire [FORMAL_PACKET_BITS - 1 : 0] active_packet = {column,   dest, count,
                                                   position, step, source,
                                                   cmap_base};
reg [7 : 0] expected_packets;
reg [3 : 0] expected_level;
reg have_previous = 0;
wire read_accept =
         !reset && sram_req_valid && sram_req_ready && !sram_req_write;
wire write_accept =
         !reset && sram_req_valid && sram_req_ready && sram_req_write;
wire finished = write_accept && count == 0;
reg expected_active;

function formal_dest_in_window;
    input [31 : 0] addr, remaining;
    input is_column;
    reg [63 : 0] endpoint;
    begin
        endpoint = {32'b0, addr} + (is_column ? {32'b0, remaining} * STRIDE
                                              : {32'b0, remaining});
        formal_dest_in_window =
            addr >= SRAM_BASE && endpoint <= {32'b0, SRAM_BASE | ~SRAM_MASK};
    end
endfunction

// Independent GO oracle in byte addresses and full-width arithmetic.
wire [63 : 0] formal_last_pixel = {32'b0, shadow_dest} +
                                  {32'b0, shadow_count} *
                                      (column_go ? STRIDE : 32'd1);
wire [63 : 0] formal_last_map_byte = {32'b0, mmio_req_data} + 64'd255;
wire formal_legal_go =
         formal_dest_in_window(shadow_dest, shadow_count, column_go) &&
         formal_dest_in_window(
             shadow_source, column_go ? COLUMN_SOURCE_LAST : SPAN_SOURCE_LAST,
             1'b0) &&
         formal_dest_in_window(mmio_req_data, 32'd255, 1'b0) &&
         mmio_req_data[7 : 0] == 0 &&
         (formal_last_pixel < mmio_req_data ||
          shadow_dest > formal_last_map_byte);

always @(posedge clk)
begin
    have_previous <= 1;
    if (!have_previous)
        assume (reset);
    assume (watched_bit < FORMAL_PACKET_BITS);
    // The single-port SRAM acknowledges each accepted request one edge later.
    if (have_previous)
        assume (sram_rsp_valid ==
                (!reset && $past(read_accept || write_accept)));
    if (reset)
    begin
        expected_level <= 0;
        expected_packets <= 0;
        expected_active <= 0;
    end
    else
    begin
        if (dequeue)
            expected_packets <= expected_packets >> 1;
        if (enqueue)
            expected_packets[expected_level[2 : 0] - {2'b0, dequeue}] <=
                submitted_packet[watched_bit];
        expected_level <= expected_level + {3'b0, enqueue} - {3'b0, dequeue};
        if (dequeue)
            expected_active <= 1;
        if (finished)
            expected_active <= 0;
    end

    if (have_previous)
    begin
        begin : command_conservation
            assert (expected_level == queue_level && queue_level <= 8);
            assert (queue_write == 3'(queue_read + queue_level));
            assert (expected_active == (state != IDLE));
            assert (busy == (expected_level != 0 || expected_active));
            if (dequeue)
                assert (!reset && queue_level != 0 && !expected_active);
            assert (enqueue ==
                    (mmio_accept && word_access && go && command_valid));
            if ($past(mmio_accept && word_access && go && !command_valid))
                assert (sticky_error);
            if (full && word_access && go)
                assert (!mmio_req_ready);
            if (finished)
                assert (expected_active);
            if (!$past(reset) && $past(dequeue))
                assert (active_packet[watched_bit] ==
                        $past(expected_packets[0]));
        end
        begin : dropped_command
            if (mmio_accept && word_access && go)
                assert (enqueue == formal_legal_go);
        end
        begin : valid_mmio_write
            if (mmio_accept && !mmio_req_can_fault && mmio_req_write)
                assert (field_write || go || status_selected);
        end
        begin : defined_status_bits
            assert ((status & ~32'h11f) == 0 &&
                    (mmio_rsp_data & ~32'h11f) == 0);
        end
        begin : command_geometry
            assert (span_dest_delta == shadow_count);
            assert (column_dest_delta == {32'b0, shadow_count} * STRIDE);
            assert (source_last_offset ==
                    (column_go ? COLUMN_SOURCE_LAST : SPAN_SOURCE_LAST));
            assert (dest_step == (column ? STRIDE : 32'd1));
            assert (spot == (column ? column_spot : span_spot));
        end
        begin : fixed_address_bits
            assert ((span_spot & ~SPAN_SOURCE_LAST) == 0);
            assert ((column_spot >> COLUMN_WRAP_BITS) == 0);
            assert (cmap_last[7 : 0] == 8'hff && sram_req_addr[1 : 0] == 0);
            assert (((dest | source | texel_addr | sram_req_addr |
                      {cmap_base, 8'b0} | {map_read_address, 2'b0}) &
                     (SRAM_MASK & ~SRAM_BASE)) == 0);
            assert ((count & SRAM_MASK) == 0);
            assert (source == 0 ||
                    formal_dest_in_window(
                        source, column ? COLUMN_SOURCE_LAST : SPAN_SOURCE_LAST,
                        1'b0));
        end
        begin : map_request_ready
            if (!reset && state != MAP_RESPONSE)
                assert (map_lookup_ready);
        end
        begin : texel_response_delivery
            if (!reset && state == TEXEL_RESPONSE)
                assert (sram_rsp_valid);
        end
        begin : transaction_safety
            if (expected_active)
                assert (formal_dest_in_window(dest, count, column));
            if (write_accept)
            begin
                assert (expected_active && state == PIXEL_WRITE);
                assert ((sram_req_addr & SRAM_MASK) == SRAM_BASE);
                assert (sram_req_mask == (4'b0001 << dest[1 : 0]));
            end
            if (!busy)
                assert (!sram_req_valid);
            if ($past(read_accept))
            begin
                assert (!read_accept);
                assert (state == ($past(map_read_valid) ? MAP_RESPONSE
                                                        : TEXEL_RESPONSE));
            end
            if (map_read_valid || map_lookup_rsp_valid)
                assert (state == MAP_RESPONSE);
            if (state == TEXEL_RESPONSE)
                assert ($past(read_accept && !map_read_valid));
            assert (state <= PIXEL_WRITE);
            if (!reset && $past(!reset && sram_req_valid && !sram_req_ready))
                assert (sram_req_valid &&
                        {sram_req_addr, sram_req_write, sram_req_mask,
                         sram_req_data} ==
                            $past({sram_req_addr, sram_req_write, sram_req_mask,
                                   sram_req_data}));
            if ($past(reset))
                assert (!busy && queue_level == 0 && state == IDLE);
        end
    end
end

genvar formal_slot;
generate
    for (formal_slot = 0; formal_slot < 8; formal_slot = formal_slot + 1)
    begin : fifo_order
        wire [2 : 0] physical_slot = queue_read + 3'(formal_slot);
        wire [FORMAL_PACKET_BITS - 1 : 0] entry = queue[physical_slot];
        always @(posedge clk)
            if (have_previous && formal_slot < queue_level)
            begin
                assert (entry[watched_bit] == expected_packets[formal_slot]);
                assert (formal_dest_in_window(entry[183 : 152],
                                              entry[151 : 120], entry[184]));
                assert (formal_dest_in_window(
                    entry[55 : 24],
                    entry[184] ? COLUMN_SOURCE_LAST : SPAN_SOURCE_LAST, 1'b0));
                assert (({entry[23 : 0], 8'b0} & SRAM_MASK) == SRAM_BASE);
            end
    end
endgenerate
