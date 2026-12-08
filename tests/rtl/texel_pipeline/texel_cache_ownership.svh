// One accepted index owns the cache from selection through retirement. A
// registered hit may transfer while the next index is being accepted.
reg previous_edge = 0;
reg lookup_in_flight;
wire take_index = lookup_valid && lookup_ready;
wire take_color = lookup_rsp_valid && lookup_rsp_ready;
always @(posedge clk)
begin
    previous_edge <= 1;
    if (reset)
        lookup_in_flight <= 0;
    else if (take_index || take_color)
        lookup_in_flight <= take_index;

    if (previous_edge)
    begin
        begin : cache_state_encoding
            assert (state <= FILL_RESPONSE);
            if (rsp_pending)
                assert (state == IDLE);
        end
        begin : cache_read_owner
            assert ((state == FILL_RESPONSE) ==
                    $past(read_valid && read_ready));
            if (!reset)
                assert (read_rsp_valid == (state == FILL_RESPONSE));
        end
        begin : lookup_order
            if (!reset)
            begin
                assert (lookup_in_flight ==
                        (refill_active || lookup_rsp_valid));
                if (lookup_in_flight && take_index)
                    assert (take_color);
                if ($past(take_index && (hit0 || hit1)))
                    assert (lookup_rsp_valid);
                if ($past(lookup_rsp_valid && !lookup_rsp_ready))
                    assert (lookup_rsp_valid &&
                            lookup_rsp_data == $past(lookup_rsp_data));
            end
        end
        begin : reset_cancels_refill
            if ($past(reset))
                assert (state == IDLE && line_valid == 0 && !lookup_in_flight);
        end
    end
end
