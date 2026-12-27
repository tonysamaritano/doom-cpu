// Start from any legal occupancy and receiver state. The reset case
// establishes the bounds, and each other transition preserves them.
reg f_past = 0;
wire f_valid = level <= RX_DEPTH && state <= WAIT_HIGH;
wire f_tx = req_write && !req_word && req_mask[0];
wire f_accept = !reset && req_valid && !(tx_level == TX_DEPTH && f_tx);
wire f_read = req_valid && !req_write && req_mask[0];
wire f_clear = req_valid && req_write && req_word && req_mask[0];
wire f_pop = f_read && !req_word && level != 0;
wire f_sample = state == STOP && rx_timer == 0;
wire f_overrun = f_sample && rx_sync && level == RX_DEPTH && !f_pop;
wire f_put = f_sample && rx_sync && !f_overrun;
wire f_refill = f_pop && level > 1;
wire f_front = f_put && (level == 0 || (level == 1 && f_pop));
wire f_idle = TX_DEPTH > 1 && tx_level == 0 && tx_left == 0;

always @(posedge clk)
begin
    f_past <= 1;
    assert (tx_full == (tx_level == TX_DEPTH));
    assert (req_ready == (!reset && !(tx_full && f_tx)));
    assert (tx_ready == (!reset && !tx_full));
    assert (tx_irq == (!reset && tx_level <= TX_TRIGGER));
    assert (tx_push == (f_accept && f_tx));
    assert (tx_pop == (!reset && tx_left == 0 && tx_level != 0));
    assert (tx_idle == f_idle);
    assert (tx == tx_shift[0]);
    assert (push == (!reset && f_put));
    assert (pop == (!reset && f_pop));
    assert (rx_available == (!reset && level != 0));
    assert (rx_error == (!reset && (overrun || framing)));
    if (f_past)
    begin
        assert (rsp_valid == (!reset && $past(f_accept)));
        if ($past(reset))
        begin
            assert (level == 0 && state == IDLE && !tx_full);
            assert (tx_level == 0 && tx_left == 0 && tx && tx_timer == 0);
            assert (!overrun && !framing);
        end
        else if ($past(f_valid))
        begin
            assert (f_valid);
            if (TX_DEPTH == 1)
                assert (tx_full ==
                        $past((f_accept && f_tx) || (tx_full && tx_left != 0)));
            assert (level + $past(f_pop) == $past(level) + $past(f_put));
            assert (overrun ==
                    $past(f_overrun ||
                          (overrun && !(f_clear && req_data[OVERRUN_BIT]))));
            assert (framing ==
                    $past((f_sample && !rx_sync) ||
                          (framing && !(f_clear && req_data[FRAMING_BIT]))));
            if ($past(f_front))
                assert (rx_byte == $past(rx_shift));
            else if (!$past(f_refill))
                assert (rx_byte == $past(rx_byte));
            if (rsp_valid)
            begin
                if ($past(f_read && req_word))
                begin
                    assert (rsp_data[31 : STATUS_BITS] == 0);
                    assert (rsp_data[TX_IDLE_BIT] == $past(f_idle));
                    assert (rsp_data[FRAMING_BIT] == $past(framing));
                    assert (rsp_data[OVERRUN_BIT] == $past(overrun));
                    assert (rsp_data[RX_VALID_BIT] == $past(level != 0));
                    assert (rsp_data[TX_READY_BIT] ==
                            $past(tx_level != TX_DEPTH));
                end
                else if ($past(f_pop))
                    assert (rsp_data == $past(rx_byte));
                else
                    assert (rsp_data == 0);
            end
        end
    end
end

// STATUS samples the pre-edge state. A write must clear idle before the
// next read, and handing the final byte to the shifter must keep it clear.
always @(posedge clk)
begin
    if (f_past && $past(!reset && tx_level <= TX_DEPTH))
    begin
        assert (tx_level + $past(tx_pop) == $past(tx_level) + $past(tx_push));
        if ($past(tx_push))
        begin
            assert (!tx_idle && tx_level != 0);
            if ($past(tx_level == 0 || (tx_level == 1 && tx_pop)))
                assert (tx_byte == $past(req_data[7 : 0]));
        end
        if ($past(tx_pop))
        begin
            assert (!tx_idle && tx_left == 10 && tx_timer == CLKS_PER_BIT - 1);
            assert (tx_shift == {1'b1, $past(tx_byte), 1'b0});
        end
        else if ($past(tx_left) == 0)
            assert (tx_left == 0 && tx_shift == $past(tx_shift));
        else if ($past(tx_timer) != 0)
        begin
            assert (tx_timer + 1 == $past(tx_timer));
            assert (tx_left == $past(tx_left) && tx_shift == $past(tx_shift));
        end
        else
        begin
            assert (tx_left + 1 == $past(tx_left) &&
                    tx_timer == CLKS_PER_BIT - 1);
            assert (tx_shift == {1'b1, $past(tx_shift[9 : 1])});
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
endgenerate
