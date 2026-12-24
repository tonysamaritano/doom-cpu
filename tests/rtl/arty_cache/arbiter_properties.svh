// One step per CPU edge. Observe the actual port bindings after flattening.
// FIFO transport and DDR service are proven separately. An arbitrary reply
// toggle may arrive once per refill, never without one. It then stays put
// until the next refill. Reset cancels the entire stream.
wire [63 : 0] f_tx, f_rx;
wire f_enqueue, f_i_grant, f_d_grant, f_i_finish, f_d_finish;
wire [2 : 0] f_i_state, f_d_state;
wire f_d_younger;
wire f_rx_store, f_rx_operand;
wire f_rx_valid, f_rx_ready, f_ddr_valid, f_ddr_ready;
wire [27 : 2] f_rx_addr;
wire [3 : 0] f_rx_mask;
wire [31 : 0] f_rx_data;

reg f_started = 0;
reg f_waiting, f_operand, f_toggle;
reg [1 : 0] f_sample;
wire f_done = f_sample[1] != f_toggle;
reg f_storing;
reg [61 : 0] f_store;
wire f_accept = d_ready && d_valid && d_write;

// Compare the age of held commands. A new tie goes to D. When either
// bank loses a tie it must win the next free slot before a new contender.
reg f_i_first, f_d_first;
wire f_d = d_command && (!f_waiting || f_storing);
wire f_i = i_command && !f_waiting;
wire f_choose_i = f_i && (!f_d || f_i_first);
wire f_push = space && (f_d || f_i);
wire f_post = f_push && !f_choose_i && f_storing;

always @(posedge clk)
begin
    f_started <= 1;
    if (reset)
    begin
        f_waiting <= 0;
        f_toggle <= 0;
        f_sample <= 0;
        f_storing <= 0;
        f_i_first <= 0;
        f_d_first <= 0;
    end
    else
    begin
        f_sample <= {f_sample[0], complete};
        if (f_done)
        begin
            f_toggle <= !f_toggle;
            f_waiting <= 0;
        end
        if (f_push && !f_post)
        begin
            f_waiting <= 1;
            f_operand <= !f_choose_i;
        end
        if (f_accept)
        begin
            f_storing <= 1;
            f_store <= {d_addr[27 : 2], d_mask, d_data};
        end
        if (f_post)
            f_storing <= 0;

        f_i_first <=
            i_command && (!d_command || f_i_first || f_d_grant) && !f_i_grant;
        f_d_first <= d_command && !f_d_grant && (!f_i_first || f_i_grant);
    end
end

always @*
begin
    if (!f_started)
        assume (reset);
    // Abstract FIFO space, subject only to the reset contract.
    if (reset)
    begin
        assume (!space);
        assert (!f_enqueue && !f_i_grant && !f_d_grant);
        assert (!i_ready && !d_ready && !i_rsp_valid && !d_rsp_valid);
    end
    else
    begin
        if (!f_waiting)
            assume (complete == f_toggle);
        if (f_sample[0] != f_toggle)
            assume (complete == f_sample[0]);

        assert (pending == f_waiting);
        // Tie ownership to both actual WAIT_FILL states. Only instruction
        // loads can reserve a second slot, and a store never enters OFFER.
        assert ((f_i_state == 4) == (f_waiting && !f_operand));
        assert ((f_d_state == 4) == (f_waiting && f_operand));
        assert (!unused_i_write && !f_d_younger);
        if (f_d_state >= 3 && f_d_state <= 6)
            assert (!store);
        assert (complete_sync == f_sample && observed == f_toggle);
        assert (!f_done || (f_waiting && f_sample[0] != f_toggle));
        if (f_waiting)
        begin
            assert (owner == f_operand);
            assert (f_operand ? !d_command : !i_command);
        end
        else
            assert (f_sample == {2{f_toggle}});
        assert (f_i_finish == (f_done && !f_operand));
        assert (f_d_finish == (f_done && f_operand));

        assert (older_i == f_i_first);
        assert (!f_i_first || (i_command && !f_d_first));
        assert (!f_d_first || d_command);
        assert (!f_i_grant || !f_d_first);
        assert (!f_d_grant || !f_i_first);
        assert (f_enqueue == f_push);
        assert (f_i_grant == (f_push && f_choose_i));
        assert (f_d_grant == (f_push && !f_choose_i));
        assert (i_miss == f_i_grant && d_miss == (f_d_grant && !f_post));

        assert (f_storing == (d_command && store));
        if (f_storing)
        begin
            assert (!d_ready);
            assert (f_store == {d_address, store_mask, store_data});
        end
        if (f_push)
        begin
            assert (f_tx[63 : 62] == {f_post, !f_choose_i});
            assert (f_tx[61 : 36] == (f_choose_i ? i_address : d_address));
            if (f_post)
                assert (f_tx[61 : 0] == f_store);
        end
    end
    // Check the handshake and inverse packing on every FIFO output word.
    assert (f_rx_valid == f_ddr_valid && f_rx_ready == f_ddr_ready);
    assert (f_rx ==
            {f_rx_store, f_rx_operand, f_rx_addr, f_rx_mask, f_rx_data});
end
