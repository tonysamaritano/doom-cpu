// One transition from arbitrary state. Even invalid requests and idle
// cycles must advance both stages of the synchronizer.
reg f_past = 0;
always @(posedge clk)
begin
    f_past <= 1;
    assert (req_ready == !reset);
    assert (!rsp_fault || rsp_valid);
    if (reset)
        assert (!rsp_valid);
    if (f_past)
    begin
        assert (meta == ($past(reset) ? 0 : $past(pins)));
        assert (levels == ($past(reset) ? 0 : $past(meta)));
        assert (rsp_valid == (!reset && $past(req_valid && !reset)));
        if (rsp_valid)
        begin
            assert (!rsp_fault == $past(!req_write && &req_mask));
            if (!rsp_fault)
                assert (rsp_data == $past(levels));
        end
    end
end
