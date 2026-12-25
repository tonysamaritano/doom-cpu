// Leave the initial DUT state arbitrary. One transition then checks every
// 32-bit value, including an increment from 0xffffffff to zero.
reg f_past = 0;
wire f_count = active || (retire && in_ddr);
wire [7 : 0] f_event;
assign f_event[0] = 1;
assign f_event[1] = retire;
assign f_event[2] = i_accepted;
assign f_event[3] = i_miss;
assign f_event[4] = i_wait;
assign f_event[5] = d_accepted;
assign f_event[6] = d_miss;
assign f_event[7] = d_wait;

always @(posedge clk)
begin
    f_past <= 1;
    if (f_past)
    begin
        assert (active == $past(!reset && f_count));
        // Reset clears all eight values, so data alone cannot detect a
        // stale selector. Check the selector transition independently.
        assert (
            selected ==
            ($past(reset) ? 0 : ($past(read) ? $past(word) : $past(selected))));
        if ($past(reset))
            assert (data == 0);
        else if (!$past(read))
            assert (data == $past(data));
        else if ($past(word) == 0)
            assert (data == $past(counters[0]));
    end
end

genvar n;
generate
    for (n = 0; n < 8; n = n + 1)
    begin : live_counts
        always @(posedge clk)
            if (f_past)
            begin
                if ($past(reset))
                    assert (counters[n] == 0);
                else if ($past(f_count && f_event[n]))
                    assert (counters[n] == $past(counters[n]) + 32'd1);
                else
                    assert (counters[n] == $past(counters[n]));
            end
    end

    // Word zero returns its pre-edge value and captures this same instant
    // for all remaining words, even if their live counts also increment.
    for (n = 0; n < 8; n = n + 1)
    begin : saved_counts
        always @(posedge clk)
            if (f_past)
            begin
                if ($past(reset))
                    assert (snapshot[n] == 0);
                else if ($past(read && word == 0))
                    assert (snapshot[n] == $past(counters[n]));
                else
                    assert (snapshot[n] == $past(snapshot[n]));
                if (n != 0 && $past(!reset && read && word == n))
                    assert (data == $past(snapshot[n]));
            end
    end
endgenerate
