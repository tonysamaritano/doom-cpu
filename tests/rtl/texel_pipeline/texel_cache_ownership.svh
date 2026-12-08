// Checked in the integrated proof, with the real cache and single-cycle SRAM
// response contract. The input is the response selected by the engine.
reg previous_edge = 0;
always @(posedge clk)
begin
    previous_edge <= 1;
    if (previous_edge)
    begin
        begin : cache_read_owner
            assert ((state == FILL_RESPONSE) ==
                    $past(read_valid && read_ready));
            if (!reset)
                assert (read_rsp_valid == (state == FILL_RESPONSE));
        end
        begin : reset_cancels_refill
            if ($past(reset))
                assert (state == IDLE && line_valid == 0);
        end
    end
end
