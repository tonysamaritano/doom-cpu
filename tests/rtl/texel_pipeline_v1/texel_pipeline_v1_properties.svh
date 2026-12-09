// The reference shifts on dequeue and follows one arbitrary bit of the
// accepted packet. The packet bit is selected independently of each command.
localparam FORMAL_PACKET_BITS = 195;
(* anyconst *) reg [7 : 0] formal_packet_bit;
wire [FORMAL_PACKET_BITS - 1 : 0] formal_packet =
                                      legacy_go
                                          ? {column_go ? OP_COLUMN : OP_SPAN,
                                             shadow_dest,
                                             shadow_count,
                                             shadow_pos,
                                             shadow_step,
                                             shadow_source,
                                             mmio_req_data}
                                      : wall_go
                                          ? {OP_WALL,      95'b0,
                                             context_bank, shadow_geometry,
                                             shadow_scale, mmio_req_data}
                                          : {plane_go ? OP_PLANE : OP_CLEAR,
                                             160'b0, mmio_req_data};

reg formal_have_previous = 0;
reg [7 : 0] formal_packets;
reg [3 : 0] formal_queue_level;
wire formal_mmio_accept = mmio_req_valid && mmio_req_ready;
wire formal_sram_accept = sram_req_valid && sram_req_ready;
wire formal_sram_read_accept = formal_sram_accept && !sram_req_write;
wire formal_setup_read_accept = formal_sram_read_accept && select_setup;

always @(posedge clk)
begin
    formal_have_previous <= 1;
    if (!formal_have_previous)
        assume (reset);
    assume (formal_packet_bit < FORMAL_PACKET_BITS);

    if (reset)
    begin
        formal_queue_level <= 0;
        formal_packets <= 0;
    end
    else
    begin
        formal_queue_level <=
            formal_queue_level + {3'b0, enqueue} - {3'b0, dequeue};
        if (dequeue)
            formal_packets <= formal_packets >> 1;
        if (enqueue)
            formal_packets[formal_queue_level[2 : 0] - {2'b0, dequeue}] <=
                formal_packet[formal_packet_bit];
    end

    begin : reset_suppresses_transfers
        if (reset)
            assert (!formal_mmio_accept && !mmio_rsp_valid && !sram_req_valid);
    end
    if (formal_have_previous)
    begin
        begin : mmio_responses
            assert ((status & ~32'h11f) == 0 &&
                    (mmio_rsp_data & ~32'h11f) == 0);
            assert (mmio_rsp_valid == (!reset && $past(formal_mmio_accept)));
            if (mmio_rsp_valid)
                assert (mmio_rsp_fault == $past(mmio_req_can_fault));
        end
        begin : stalled_sram_offer
            if (!reset && $past(!reset && sram_req_valid && !sram_req_ready))
            begin
                assert (sram_req_valid && select_setup == $past(select_setup));
                assert ({sram_req_write, sram_req_addr, sram_req_mask} ==
                        $past({sram_req_write, sram_req_addr, sram_req_mask}));
                if (sram_req_write)
                    assert (sram_req_data == $past(sram_req_data));
            end
        end
        begin : colormap_endpoint_encoding
            assert (legacy_cmap_last[7 : 0] == 8'hff);
        end
        begin : sram_read_owner
            assert (setup_waiting == $past(formal_setup_read_accept));
            assert (setup_rsp_valid == (!reset && sram_rsp_valid &&
                                        $past(formal_setup_read_accept)));
            assert (pixel_rsp_valid == (!reset && sram_rsp_valid &&
                                        !$past(formal_setup_read_accept)));
        end
        begin : context_lifetime
            assert (context_index <= CONTEXT_WORDS);
            if (!context_open)
                assert (context_index == 0);
            if (active_wall)
                assert (setup_active);
            if (!reset && active_wall && $past(!reset && active_wall))
                assert (wall_context == $past(wall_context));
        end
        begin : ordered_admission
            assert (formal_queue_level == queue_level && queue_level <= 8);
            assert (queue_write == 3'(queue_read + queue_level));
            if (enqueue)
                assert (formal_mmio_accept && queue_level < 8);
            if (dequeue)
                assert (!setup_active && queue_level > 0);
            if (legacy_pixel_valid)
                assert (!setup_active && queue_level == 0);
            if (head_pixel_valid && pixel_ready && !reset)
                assert (dequeue && !setup_start);
        end
        begin : busy_covers_work
            if (sram_req_valid || held_setup || setup_waiting)
                assert (busy || reset);
            if ($past(formal_mmio_accept && !mmio_req_write &&
                      status_selected && word_access) &&
                !reset)
                assert (mmio_rsp_data[0] ==
                        $past(queue_level != 0 || setup_active || pixel_busy));
        end
        begin : reset_cancels_work
            if ($past(reset))
                assert (!setup_active && !pixel_busy && queue_level == 0 &&
                        !held_setup && !setup_waiting);
        end
    end
end

// A published context stays immutable from enqueue through its last queued
// or active wall. Count references from the packet tags, independent of the
// retain/release counters in the wrapper.
wire [7 : 0] formal_waiting_wall[0 : 1];
genvar formal_bank;
generate
    for (formal_bank = 0; formal_bank < 2; formal_bank = formal_bank + 1)
    begin : wall_context_ownership
        wire [3 : 0] expected_users = {3'b0,
                                       active_wall &&
                                           active_bank == formal_bank[0]} +
                                      $countones(
                                          formal_waiting_wall[formal_bank]);
        always @(posedge clk)
            if (formal_have_previous)
            begin
                assert (context_users[formal_bank] == expected_users);
                if (context_open && !context_complete &&
                    context_bank == formal_bank[0])
                    assert (expected_users == 0);
            end
    end
endgenerate

genvar formal_slot;
generate
    for (formal_slot = 0; formal_slot < 8; formal_slot = formal_slot + 1)
    begin : setup_fifo_order
        wire [2 : 0] slot = queue_read + 3'(formal_slot);
        wire [FORMAL_PACKET_BITS - 1 : 0] entry = queue[slot];
        wire queued_wall =
                 formal_slot < queue_level && entry[194 : 192] == OP_WALL;
        assign formal_waiting_wall[0][formal_slot] = queued_wall && !entry[96];
        assign formal_waiting_wall[1][formal_slot] = queued_wall && entry[96];
        always @(posedge clk)
            if (formal_have_previous && formal_slot < queue_level)
                assert (entry[formal_packet_bit] ==
                        formal_packets[formal_slot]);
    end
endgenerate
