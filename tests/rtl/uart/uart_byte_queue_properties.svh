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
