// Check every address by choosing one arbitrary, constant word address.
(* anyconst *) reg [5 : 0] watched;
reg previous_edge = 0;
always @(posedge clk)
begin
    previous_edge <= 1;
    if (previous_edge)
    begin
        if ($past(enable && write && addr == watched))
            assert (words[watched] == $past(din));
        else
            assert (words[watched] == $past(words[watched]));
        if ($past(enable && !write))
            assert (dout == $past(words[addr]));
        else
            assert (dout == $past(dout));
    end
end
