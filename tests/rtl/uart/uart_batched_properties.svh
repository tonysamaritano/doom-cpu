localparam integer LIMIT = 20 * CLKS_PER_BIT;
wire [31 : 0] left = rx_wait[QUIET_BITS] ? 0 : rx_wait + 32'd1;
wire legal = f_valid && left <= LIMIT;
// Each byte still short of the threshold can delay service by
// at most one timeout. Even a push at the last clock must lower
// this bound if the consumer has not taken another byte.
wire [31 : 0] bound = (RX_TRIGGER - 1 - level) * LIMIT + left;
always @(posedge clk)
begin
    assert (rx_irq ==
            (!reset && level != 0 && (level >= RX_TRIGGER || left == 0)));
    if (legal && rx_available && !rx_irq)
        assert (bound > 0 && bound <= (RX_TRIGGER - 1) * LIMIT);
    if (f_past && $past(reset))
        assert (left == 0 && &rx_wait);
    if (f_past && $past(!reset && legal))
    begin
        assert (legal);
        // Reconstruct expiry from the previous tick. A simultaneous byte
        // reloads the timer even when it would otherwise expire.
        assert (rx_irq ==
                (!reset && level != 0 &&
                 (level >= RX_TRIGGER || $past(!f_put && left <= 1))));
        if ($past(!f_put && left == 1))
            assert (&rx_wait);
        if ($past(f_put))
            assert (left == LIMIT);
        else if ($past(left) != 0)
            assert (left + 1 == $past(left));
        else
            assert (left == 0);
        if (!reset && !rx_irq && $past(rx_available && !rx_irq && !f_pop))
            assert (rx_available && bound < $past(bound));
    end
end
