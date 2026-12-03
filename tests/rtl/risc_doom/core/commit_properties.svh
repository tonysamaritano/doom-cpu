reg started = 0;
always @(posedge clk)
begin
    started <= 1;
    if (!started)
        assume (reset);
    if (started)
    begin
        if ($past(reset))
            assert (!halted && !trap_active);
        if ($past(halted && !reset))
            assert (halted);
        if ($past(valid && fault && trap_active && !halted && !reset))
        begin
            assert (halted);
            assert (trap_vector == $past(trap_vector) &&
                    trap_pc == $past(trap_pc));
            assert (trap_value == $past(trap_value) &&
                    trap_cause == $past(trap_cause));
        end
        if ($past(live && fault && !trap_active))
        begin
            assert (trap_active && !halted);
            assert (trap_pc == $past(pc));
        end
        if (live && fault)
            assert (!retire_valid && !wb_write && flush);
    end
end
