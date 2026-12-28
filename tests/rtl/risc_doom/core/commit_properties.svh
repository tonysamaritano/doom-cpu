reg started = 0;
// Required only for a valid packet. The standalone proof takes this
// contract as input. The core proof establishes it at this very port.
(* keep *) wire f_pc_step = !valid || sequential_pc == pc + 32'd4;
// Check the capacity decisions even on reset, when the architectural
// strobes alone would hide a dependency on reset.
wire f_irq_write = valid && !fault && unit_class == `RD_CLASS_SYSTEM &&
                   operation == `RD_OP_CSRW && csr == 3'd4;
wire f_pending = !halted && !trap_active && irq_external &&
                 (f_irq_write ? value[0] : interrupt_enable);
always @(posedge clk)
begin
    // Request cancellation must coincide exactly with architectural flush,
    // including a fault taking priority over a coincident interrupt.
    assert (flush == ((live && (fault || repair)) || irq_take));
    assert (irq_pending == f_pending);
    assert (flush_pending == ((valid && !halted && (fault || repair)) ||
                              (f_pending && !irq_defer)));
    assert (flush == (!reset && flush_pending));
    assert (irq_waiting == (!reset && irq_pending));
    started <= 1;
    if (!started)
        assume (reset);
    if (started)
    begin
        if ($past(reset))
            assert (!deferred_redirect);
        if ($past(irq_take || (live && fault && !trap_active) ||
                  (retire_valid && returning)))
            assert (deferred_redirect && fetch_redirect && fetch_target == pc);
        if (!deferred_redirect && retire_valid && taken && !returning &&
            !prediction)
            assert (fetch_redirect && fetch_target == value);
        if (!deferred_redirect && !taken && !prediction)
            assert (!fetch_redirect);
        if (retire_valid && prediction && !irq_take)
        begin
            // Standalone WB also sees impossible input combinations.
            // TRET must flush even with both prediction and taken asserted.
            assert (flush == (returning || !taken));
            if (!taken && !deferred_redirect)
                assert (fetch_redirect && fetch_target == sequential_pc);
        end
        if (retire_valid && !returning && !irq_take)
        begin
            assert (flush == (taken != prediction));
            if (flush)
                assert (redirect_valid &&
                        redirect_pc == (taken ? value : pc + 4));
        end
        if (retire_valid && unit_class == `RD_CLASS_JUMP)
            assert (wb_data == pc + 4);
        if (live && fault && !trap_active)
            assert (flush && redirect_valid && redirect_pc == trap_vector);
        if ($past(reset))
            assert (!halted && !trap_active && !interrupt_enable);
        if ($past(halted && !reset))
            assert (halted);
        if ($past(!reset))
            assert (
                interrupt_enable ==
                $past(csr_write && csr == 3'd4 ? value[0] : interrupt_enable));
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
        if ($past(live && !trap_active && !illegal && !bad_target &&
                  (data_misaligned || data_access_fault)))
        begin
            assert (trap_value == $past(value));
            assert (trap_cause ==
                    $past((unit_class == `RD_CLASS_LOAD ? 32'd4 : 32'd6) +
                          {31'b0, data_access_fault}));
        end
        if (live && fault)
            assert (!retire_valid && !wb_write && !irq_take && flush);
        if (reset || halted || trap_active || irq_defer || !irq_external ||
            !irq_enabled)
            assert (!irq_take);
        else if (!valid || !fault)
        begin
            assert (irq_take && flush && redirect_valid);
            assert (redirect_pc == (csr_write && csr == 3'd0
                                        ? {value[31 : 2], 2'b00}
                                        : trap_vector));
            assert (retire_valid == valid);
        end
        if ($past(irq_take))
        begin
            assert (trap_active && !halted);
            assert (trap_cause == 32'h8000000b && trap_value == 0);
            assert (trap_pc == $past(!valid ? pc : taken ? value : pc + 32'd4));
        end
        if ($past(retire_valid && returning))
            assert (!trap_active);
        if (retire_valid && system_op && operation == `RD_OP_CSRR &&
            csr == 3'd4)
            assert (wb_data == {31'b0, interrupt_enable});
    end
end
