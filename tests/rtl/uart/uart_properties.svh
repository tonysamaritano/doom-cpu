// Start from any legal occupancy and receiver state. The reset case
// establishes the bounds, and each other transition preserves them.
reg f_past = 0;
wire f_valid = level <= RX_DEPTH && state <= WAIT_HIGH;
wire f_tx = req_write && !req_word && req_mask[0];
wire f_accept = !reset && req_valid && !(tx_full && f_tx);
wire f_read = req_valid && !req_write && req_mask[0];
wire f_clear = req_valid && req_write && req_word && req_mask[0];
wire f_pop = f_read && !req_word && level != 0;
wire f_sample = state == STOP && rx_timer == 0;
wire f_overrun = f_sample && rx_sync && level == RX_DEPTH && !f_pop;
wire f_put = f_sample && rx_sync && !f_overrun;
wire f_refill = f_pop && level > 1;
wire f_front = f_put && (level == 0 || (level == 1 && f_pop));
wire [3 : 0] f_status = {framing, overrun, level != 0, !tx_full};

always @(posedge clk)
begin
    f_past <= 1;
    assert (req_ready == (!reset && !(tx_full && f_tx)));
    assert (tx_ready == (!reset && !tx_full));
    assert (rx_available == (!reset && level != 0));
    assert (rx_error == (!reset && (overrun || framing)));
    if (f_past)
    begin
        assert (rsp_valid == (!reset && $past(f_accept)));
        if ($past(reset))
        begin
            assert (level == 0 && state == IDLE && !tx_full);
            assert (!overrun && !framing);
        end
        else if ($past(f_valid))
        begin
            assert (f_valid);
            assert (tx_full ==
                    $past((f_accept && f_tx) || (tx_full && tx_left != 0)));
            assert (level + $past(f_pop) == $past(level) + $past(f_put));
            assert (overrun ==
                    $past(f_overrun || (overrun && !(f_clear && req_data[2]))));
            assert (framing == $past((f_sample && !rx_sync) ||
                                     (framing && !(f_clear && req_data[3]))));
            if ($past(f_front))
                assert (rx_byte == $past(rx_shift));
            else if (!$past(f_refill))
                assert (rx_byte == $past(rx_byte));
            if (rsp_valid)
            begin
                if ($past(f_read && req_word))
                    assert (rsp_data == $past(f_status));
                else if ($past(f_pop))
                    assert (rsp_data == $past(rx_byte));
                else
                    assert (rsp_data == 0);
            end
        end
    end
end

generate
    if (RX_TRIGGER == 1)
    begin : f_immediate
        always @(posedge clk)
            assert (rx_irq == rx_available);
    end
    else
    begin : f_batched
        localparam integer LIMIT = 20 * CLKS_PER_BIT;
        wire [31 : 0] left = rx_wait;
        wire legal = f_valid && left <= LIMIT;
        // Each byte still short of the threshold can delay service by
        // at most one timeout. Even a push at the last clock must lower
        // this bound if the consumer has not taken another byte.
        wire [31 : 0] bound = (RX_TRIGGER - 1 - level) * LIMIT + left;
        always @(posedge clk)
        begin
            assert (rx_irq == (!reset && level != 0 &&
                               (level >= RX_TRIGGER || left == 0)));
            if (legal && rx_available && !rx_irq)
                assert (bound > 0 && bound <= (RX_TRIGGER - 1) * LIMIT);
            if (f_past && $past(reset))
                assert (left == 0);
            if (f_past && $past(!reset && legal))
            begin
                assert (legal);
                if ($past(f_put))
                    assert (left == LIMIT);
                else if ($past(left) != 0)
                    assert (left + 1 == $past(left));
                else
                    assert (left == 0);
                if (!reset && !rx_irq &&
                    $past(rx_available && !rx_irq && !f_pop))
                    assert (rx_available && bound < $past(bound));
            end
        end
    end
    if (RX_DEPTH > 1)
    begin : f_queue
        // Observe an arbitrary cell. Its distance from the first tail
        // element identifies the sole legal write slot on this edge.
        (* anyconst *) wire [INDEX_BITS - 1 : 0] slot;
        wire [INDEX_BITS - 1 : 0] distance = slot - head;
        wire [7 : 0] byte_at_slot = bytes[slot];
        wire f_store = f_put && !f_front && {1'b0, distance} + 1 == level;
        always @(posedge clk)
        begin
            if (f_past && $past(reset))
                assert (head == 0);
            if (f_past && $past(!reset && f_valid))
            begin
                assert (head == $past(head + f_refill));
                assert (byte_at_slot == ($past(f_store) ? $past(rx_shift)
                                                        : $past(byte_at_slot)));
                if ($past(f_refill && distance == 0))
                begin
                    assert (!$past(f_store));
                    assert (rx_byte == $past(byte_at_slot));
                end
            end
        end
    end
endgenerate
