// An arbitrary payload bit represents every bit of every accepted command.
// The reference FIFO shifts on removal; it has no circular read/write pointer.
localparam FORMAL_PACKET_BITS = 2 + 5 * 32 + 24;
(* anyconst *) reg [$clog2(FORMAL_PACKET_BITS) - 1 : 0] watched_bit;
wire formal_direct_mode = DIRECT_COMMANDS != 0;
wire formal_is_column = formal_direct_mode ? command_column : column_go;
wire [31 : 0] formal_dest = formal_direct_mode ? command_dest : shadow_dest;
wire [31 : 0] formal_count = formal_direct_mode ? command_count : shadow_count;
wire [31 : 0] formal_pos = formal_direct_mode ? command_pos : shadow_pos;
wire [31 : 0] formal_step = formal_direct_mode ? command_step : shadow_step;
wire [31 : 0] formal_source =
                  formal_direct_mode ? command_source : shadow_source;
wire [31 : 0] formal_cmap = formal_direct_mode ? command_cmap : mmio_req_data;
wire formal_submit = formal_direct_mode ? (command_valid && command_ready)
                                        : (mmio_accept && word_access && go);
wire [FORMAL_PACKET_BITS - 1 : 0] submitted_packet = {
                                      overlap_safe_go, formal_is_column,
                                      formal_dest,     formal_count,
                                      formal_pos,      formal_step,
                                      formal_source,   formal_cmap[31 : 8]};
wire [FORMAL_PACKET_BITS - 1 : 0] active_packet = {active_overlap_safe,
                                                   column,
                                                   write_dest,
                                                   write_count,
                                                   position,
                                                   step,
                                                   source,
                                                   cmap_base};
reg [7 : 0] expected_packets;
reg [3 : 0] expected_level;
reg have_previous = 0;
wire read_accept =
         !reset && sram_req_valid && sram_req_ready && !sram_req_write;
wire write_accept =
         !reset && sram_req_valid && sram_req_ready && sram_req_write;
wire finished = write_accept && write_count == 0;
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
wire [63 : 0] formal_last_pixel = {32'b0, formal_dest} +
                                  {32'b0, formal_count} *
                                      (formal_is_column ? STRIDE : 32'd1);
wire [63 : 0] formal_last_map_byte = {32'b0, formal_cmap} + 64'd255;
wire formal_legal_go =
         formal_dest_in_window(formal_dest, formal_count, formal_is_column) &&
         formal_dest_in_window(
             formal_source,
             formal_is_column ? COLUMN_SOURCE_LAST : SPAN_SOURCE_LAST, 1'b0) &&
         formal_dest_in_window(formal_cmap, 32'd255, 1'b0) &&
         formal_cmap[7 : 0] == 0 &&
         (formal_last_pixel < formal_cmap ||
          formal_dest > formal_last_map_byte);

always @(posedge clk)
begin
    have_previous <= 1;
    if (!have_previous)
        assume (reset);
    assume (watched_bit < FORMAL_PACKET_BITS);
    // Reads return on the next edge. The SoC also acknowledges stores;
    // the direct port also supports an adapter that replies only to reads.
    if (have_previous)
    begin
        if (reset)
            assume (!sram_rsp_valid);
        else if ($past(read_accept) ||
                 (!formal_direct_mode && $past(write_accept)))
            assume (sram_rsp_valid);
        else if (!$past(write_accept))
            assume (!sram_rsp_valid);
    end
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
        begin : command_port_mode
            if (formal_direct_mode)
            begin
                assert (command_ready == (!reset && expected_level < 8));
                assert (command_busy == busy &&
                        command_queue_level == expected_level);
                assert (!mmio_req_ready && !mmio_rsp_valid);
                assert (!reset || !sram_req_valid);
            end
            else
            begin
                assert (!command_ready && !command_error && !direct_accept);
                assert ({go_column, go_dest, go_count, go_pos, go_step,
                         go_source, go_cmap} ==
                        {column_go, shadow_dest, shadow_count, shadow_pos,
                         shadow_step, shadow_source, mmio_req_data});
            end
        end
        begin : command_conservation
            assert (expected_level == queue_level && queue_level <= 8);
            assert (queue_write == 3'(queue_read + queue_level));
            assert (expected_active == active);
            assert (busy == (expected_level != 0 || expected_active));
            if (dequeue)
                assert (!reset && queue_level != 0 && !expected_active);
            assert (enqueue == (formal_submit && command_legal));
            if ($past(mmio_accept && word_access && go && !command_legal))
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
            if (formal_submit)
                assert (enqueue == formal_legal_go);
            if (formal_direct_mode)
                assert (command_error == (formal_submit && !formal_legal_go));
        end
        begin : valid_mmio_write
            if (mmio_accept && !mmio_req_can_fault && mmio_req_write)
                assert (field_write || go || status_selected);
        end
        begin : defined_status_bits
            assert ((status & ~32'h11f) == 0 &&
                    (mmio_rsp_data & ~32'h11f) == 0);
        end
        begin : combine_eligibility
            assert (combine_span ==
                    (COMBINE_SPANS != 0 && active_overlap_safe && !column));
            assert (pixel_shift[2 : 0] == 0);
            if (COMBINE_SPANS == 0)
                assert (!combine_span && !continue_buffering);
            if (formal_submit && command_legal)
                assert (overlap_safe_go ==
                        (formal_last_pixel < formal_source ||
                         {32'b0, formal_source} + source_last_offset <
                             formal_dest));
        end
        begin : command_geometry
            assert (span_dest_delta == formal_count);
            assert (column_dest_delta == {32'b0, formal_count} * STRIDE);
            assert (source_last_offset ==
                    (formal_is_column ? COLUMN_SOURCE_LAST : SPAN_SOURCE_LAST));
            assert (dest_step == (column ? STRIDE : 32'd1));
            assert (spot == (column ? column_spot : span_spot));
        end
        begin : fixed_address_bits
            assert ((span_spot & ~SPAN_SOURCE_LAST) == 0);
            assert ((column_spot >> COLUMN_WRAP_BITS) == 0);
            assert (cmap_last[7 : 0] == 8'hff && sram_req_addr[1 : 0] == 0);
            assert (((write_dest | source | texel_addr | sram_req_addr |
                      {cmap_base, 8'b0} | {map_read_address, 2'b0}) &
                     (SRAM_MASK & ~SRAM_BASE)) == 0);
            assert (((count | write_count) & SRAM_MASK) == 0);
            assert (source == 0 ||
                    formal_dest_in_window(
                        source, column ? COLUMN_SOURCE_LAST : SPAN_SOURCE_LAST,
                        1'b0));
        end
        begin : transaction_safety
            if (expected_active)
            begin
                assert (formal_dest_in_window(write_dest, write_count, column));
            end
            if (write_accept)
            begin
                assert (expected_active && write_pending);
                assert ((sram_req_addr & SRAM_MASK) == SRAM_BASE);
                assert (sram_req_addr == {write_dest[31 : 2], 2'b0});
                assert (sram_req_mask[write_dest[1 : 0]]);
                if (!combine_span)
                    assert (sram_req_mask == (4'b0001 << write_dest[1 : 0]));
            end
            if (!$past(reset) && $past(texel_accepted && count != 0))
                assert (position == $past(position + step) &&
                        count == $past(count - 1'b1));
            if ($past(advance_pixel))
                assert (write_dest == $past(write_dest + dest_step) &&
                        write_count == $past(write_count - 1'b1));
            if (held_request == SRAM_WRITE)
                assert (active && write_pending);
            if (held_request == SRAM_REFILL)
                assert (refill_active && (reset || map_read_valid));
            if (held_request == SRAM_TEXEL)
                assert (active && !issue_done && !texel_spill_valid &&
                        (active_overlap_safe || !serial_pixel_live));
            if (!busy)
                assert (!sram_req_valid && !write_pending);
            if (!reset)
            begin
                assert ((reply_owner == SRAM_TEXEL) == $past(texel_accepted));
                assert ((reply_owner == SRAM_REFILL) ==
                        $past(read_accept && request_owner == SRAM_REFILL));
                assert (texel_returned == $past(texel_accepted));
            end
            if (!reset && $past(!reset && sram_req_valid && !sram_req_ready))
                assert (sram_req_valid &&
                        {sram_req_addr, sram_req_write, sram_req_mask,
                         sram_req_data} ==
                            $past({sram_req_addr, sram_req_write, sram_req_mask,
                                   sram_req_data}));
            if ($past(reset))
                assert (!busy && queue_level == 0 && !active);
        end
    end
end

// Count tokens between read issue and destination advancement. A partial
// combined word has already advanced past each lane it contains. A word
// waiting for its store grant still owns its final lane.
reg formal_lookup_pending;
wire [3 : 0] pixels_in_flight = {3'b0, reply_owner == SRAM_TEXEL} +
                                texel_spill_valid + formal_lookup_pending +
                                write_pending;
wire [32 : 0] pixels_not_issued = issue_done ? 0 : {1'b0, count} + 1'b1;
always @(posedge clk)
begin
    if (reset)
        formal_lookup_pending <= 0;
    else if (map_lookup_accepted || mapped_pixel)
        formal_lookup_pending <= map_lookup_accepted;
    if (have_previous && !reset)
    begin : pixel_conservation
        assert (formal_lookup_pending ==
                (refill_active || map_lookup_rsp_valid));
        assert (!(texel_spill_valid && texel_returned));
        if (active)
            assert (pixels_not_issued + pixels_in_flight ==
                    {1'b0, write_count} + 1'b1);
        else
            assert (pixels_in_flight == 0 && !serial_pixel_live);
        if (finished)
            assert (pixels_in_flight == 1 && issue_done);
        if (dequeue)
            assert (pixels_in_flight == 0);
        if (active && !active_overlap_safe)
        begin : alias_order
            // combine_eligibility checks both source endpoints at GO.
            // command_conservation carries that decision to this command.
            assert (pixels_in_flight <= 1);
            assert (serial_pixel_live == (pixels_in_flight != 0));
            if (texel_accepted)
                assert (pixels_in_flight == 0);
        end
    end
end

// Scoreboard of the single return that can wait while a lookup is stalled.
// Every lookup receives the corresponding sampled SRAM lane, in issue order.
reg [1 : 0] saved_count;
reg [7 : 0] saved_byte;
wire [7 : 0] returned_byte = sram_rsp_data[8 * reply_lane +: 8];
always @(posedge clk)
begin
    if (reset)
        saved_count <= 0;
    else
    begin
        saved_count <= saved_count + texel_returned - map_lookup_accepted;
        if (texel_returned)
            saved_byte <= returned_byte;
    end
    if (have_previous)
    begin : texel_order
        assert (saved_count == {1'b0, texel_spill_valid});
        if (saved_count != 0)
            assert (saved_byte == texel_spill);
        if (texel_returned)
            assert (reply_lane == $past(texel_addr[1 : 0]));
        if (map_lookup_accepted)
        begin
            assert (saved_count != 0 || texel_returned);
            assert (map_lookup_index ==
                    (saved_count == 0 ? returned_byte : saved_byte));
        end
        if (held_request != SRAM_NONE)
            assert (reply_owner == SRAM_NONE);
    end
end

// Each lookup selects one byte. At an SRAM grant the mask must account
// for exactly the selections since the last grant, in the same aligned word.
generate
    if (COMBINE_SPANS != 0)
    begin : buffered_write
        reg [3 : 0] selected;
        reg [31 : 0] selected_address, selected_data;
        wire [3 : 0] lane = 4'b0001 << write_dest[1 : 0];
        always @(posedge clk)
        begin
            if (reset || write_accept)
                selected <= 0;
            else if (mapped_pixel)
            begin
                selected <= selected | lane;
                selected_address <= {write_dest[31 : 2], 2'b0};
                selected_data[8 * write_dest[1 : 0] +: 8] <=
                    map_lookup_rsp_data;
            end
            if (have_previous)
            begin
                assert (selected == write_mask);
                if (selected != 0)
                begin
                    assert (expected_active);
                    assert (selected_address == {write_dest[31 : 2], 2'b0});
                    // Every span group stays in a single aligned SRAM word.
                    assert (selected == 1 || selected == 2 || selected == 4 ||
                            selected == 8 || selected == 3 || selected == 6 ||
                            selected == 12 || selected == 7 || selected == 14 ||
                            selected == 15);
                    if (!write_pending)
                    begin
                        assert (combine_span && !column);
                        assert (write_dest[1 : 0] != 0 &&
                                (selected >> write_dest[1 : 0]) == 0);
                        assert ((selected << 1) & lane);
                    end
                end
                if (write_pending)
                begin
                    assert ((selected >> write_dest[1 : 0]) == 1);
                    if (!combine_span)
                        assert (selected == lane);
                end
                if (mapped_pixel)
                    assert ((selected & lane) == 0);
                if (write_accept)
                begin
                    assert (selected_address == sram_req_addr &&
                            selected == sram_req_mask);
                    assert ((selected >> write_dest[1 : 0]) == 1);
                end
                if ($past(reset) || $past(write_accept))
                    assert (selected == 0);
            end
        end
        genvar byte_lane;
        for (byte_lane = 0; byte_lane < 4; byte_lane = byte_lane + 1)
        begin : selected_color
            always @(posedge clk)
                if (have_previous)
                begin
                    if (selected[byte_lane])
                        assert (write_data[8 * byte_lane +: 8] ==
                                selected_data[8 * byte_lane +: 8]);
                    else
                        assert (write_data[8 * byte_lane +: 8] == 0);
                end
        end
    end
    else
    begin : single_byte_write
        reg [7 : 0] selected_byte;
        always @(posedge clk)
        begin
            if (mapped_pixel)
                selected_byte <= map_lookup_rsp_data;
            if (have_previous && write_pending)
                assert (write_data[8 * write_dest[1 : 0] +: 8] ==
                        selected_byte);
        end
    end
endgenerate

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
