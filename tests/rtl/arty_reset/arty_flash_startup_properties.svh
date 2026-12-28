// Compare every cycle to the original saturating startup counter. No
// assumption on the time or duration of a calibration loss.
reg [4 : 0] reference = 0;
always @(posedge clk)
    if (!running)
        reference <= 0;
    else if (!reference[4])
        reference <= reference + 1'b1;

always @*
begin
    assert (count == reference[3 : 0]);
    assert (reset == {COPIES{!reference[4]}});
    assert (flash_cs_n == (!running || !reference[4] || selected_n));
    assert (cclk == (reference[4] ? flash_clk : reference[1]));
end
