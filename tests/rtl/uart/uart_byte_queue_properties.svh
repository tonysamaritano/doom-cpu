// Check the caller and the storage together in each UART instance.
reg f_past = 0;
wire f_valid = level <= DEPTH;
wire f_refill = pop && level > 1;
wire f_front = push && (level == 0 || (level == 1 && pop));
always @(posedge clk)
begin
    f_past <= 1;
    if (reset)
        assert (!push && !pop);
    else if (f_valid)
    begin
        assert (!pop || level != 0);
        assert (!push || level < DEPTH || pop);
    end
    if (f_past && $past(reset))
        assert (level == 0);
    if (f_past && $past(!reset && f_valid))
    begin
        assert (f_valid);
        assert (level + $past(pop) == $past(level) + $past(push));
        if ($past(f_front))
            assert (front == $past(data));
        else if (!$past(f_refill))
            assert (front == $past(front));
    end
end

generate
    if (DEPTH > 1)
    begin : f_queue
        // Observe an arbitrary cell. Its distance from the first tail
        // element identifies the sole legal write slot on this edge.
        (* anyconst *) wire [INDEX_BITS - 1 : 0] slot;
        wire [INDEX_BITS - 1 : 0] distance = slot - head;
        wire [7 : 0] byte_at_slot = bytes[slot];
        wire f_store = push && !f_front && {1'b0, distance} + 1 == level;
        always @(posedge clk)
        begin
            if (f_past && $past(reset))
                assert (head == 0);
            if (f_past && $past(!reset && f_valid))
            begin
                assert (head == $past(head + f_refill));
                assert (byte_at_slot ==
                        ($past(f_store) ? $past(data) : $past(byte_at_slot)));
                if ($past(f_refill && distance == 0))
                begin
                    assert (!$past(f_store));
                    assert (front == $past(byte_at_slot));
                end
            end
        end
    end
endgenerate
