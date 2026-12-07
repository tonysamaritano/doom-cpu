// Reference FIFO of accepted decode PCs. Track a symbolic PC predicate,
// sufficient for order for every possible PC, without a wide FIFO mux.
(* anyconst *) reg [31 : 0] watched_pc;
reg [2 : 0] entries;
reg [1 : 0] count;
wire pop = w_valid;
wire push = d_ready && d_valid;
wire [1 : 0] after_pop = count - pop;
wire [2 : 0] shifted = pop ? (entries >> 1) : entries;
(* anyconst *) reg watch_rhs;
wire [4 : 0] watched_src = watch_rhs ? source_b : source_a;
wire [31 : 0] watched_value = watch_rhs ? rhs[31 : 0] : lhs[31 : 0];
reg past_valid = 0;
always @(posedge clk)
begin
    past_valid <= 1;
    if (!past_valid)
        assume (reset);
    if (reset || flush || halted)
    begin
        count <= 0;
        entries <= 0;
    end
    else
    begin
        count <= after_pop + push;
        entries <=
            shifted |
            ((push && (d_pc == watched_pc)) ? (3'b001 << after_pop) : 3'b000);
    end
    if (past_valid)
    begin
        assert (count == ({1'b0, x_valid} + {1'b0, m_valid} + {1'b0, w_valid}));
        if (w_valid)
            assert (entries[0] == (w_pc == watched_pc));
        if (m_valid)
            assert (entries[w_valid] == (m_pc == watched_pc));
        if (x_valid)
            assert (entries[{1'b0, w_valid} + {1'b0, m_valid}] ==
                    (x_pc == watched_pc));
        assert ((entries >> count) == 0);
        if (reset || halted || flush)
        begin
            assert (!push && !issue_valid && !ext_valid && !dmem_req_valid);
        end
        if (reset || halted)
            assert (!wb_write && !retire_valid);
        if (wb_write)
            assert (w_valid && wb_rd != 0 && retire_valid);
        if (dmem_req_valid || lsu_done)
            assert (m_valid && m_memory && m_issued && !w_valid);
        if (ext_done)
            assert (m_valid && m_extension && m_issued && !w_valid);
        if (ENABLE_MULDIV && !reset)
            assert (ext_ready == (!(m_extension && m_issued) || ext_done));
        if (!reset)
            assert (issue_ready == !(m_memory && m_issued));
        if (x_valid && x_class == `RD_CLASS_LOAD)
            assert (x_op < 5);
        if (x_valid && x_class == `RD_CLASS_STORE)
            assert (x_op < 3);
        if (m_valid && m_class == `RD_CLASS_LOAD)
            assert (m_op < 5);
        if (m_valid && m_class == `RD_CLASS_STORE)
            assert (m_op < 3);
        if (x_valid && x_class == `RD_CLASS_EXT)
            assert (x_op < 8);
        if (m_valid && m_extension)
            assert (m_op < 8);
        if (m_issued)
        begin
            assert (m_valid && (m_memory || m_extension) && !w_valid);
            assert (!flush);
        end
        if ($past(live && m_issued && !m_done))
            assert (m_issued && m_pc == $past(m_pc));
        if ($past(live && m_issued && m_done))
            assert (w_valid && w_pc == $past(m_pc));
        if ($past(reset))
            assert (!w_valid && w_pc == RESET_PC);
        else if ($past(redirect_valid))
            assert (!w_valid && w_pc == $past(redirect_pc));
        else if ($past(retire_valid && !m_done))
            assert (!w_valid && w_pc == $past(w_pc + 32'd4));
        else if (!$past(live && m_done))
            assert (w_pc == $past(w_pc));
        if (issue_valid)
        begin
            assert (m_store ? m_op < 3 : m_op < 5);
            assert (!m_issued && !flush && !halted);
        end
        if (ext_valid)
            assert (!m_issued && !issue_valid && !flush && !halted);
        if ($past(ext_valid && ext_ready) && !reset)
            assert (m_valid && m_extension && m_issued);
        if ($past(live && m_valid && m_extension && !ext_done) && !reset)
        begin
            assert (m_valid && m_extension);
            assert ({m_pc, m_rd, m_op, m_value, m_store_data} ==
                    $past({m_pc, m_rd, m_op, m_value, m_store_data}));
        end
        if ($past(live && m_valid && m_extension && ext_done))
        begin
            assert (w_valid && w_class == `RD_CLASS_EXT);
            assert ({w_pc, w_rd, w_value} == $past({m_pc, m_rd, ext_result}));
        end
        if (push)
        begin
            assert (count < 3 || pop);
            if (watched_src != 0 && x_valid && watched_src == x_rd)
            begin
                assert (early_result(x_class));
                assert (watched_value == x_value);
            end
            else if (watched_src != 0 && m_valid && watched_src == m_rd)
            begin
                assert (early_result(m_class) || m_load_ready ||
                        (m_extension && ext_done));
                assert (watched_value == (m_class == `RD_CLASS_LOAD
                                              ? load_result
                                          : m_extension ? ext_result
                                                        : m_value));
            end
            else if (wb_write && watched_src == wb_rd)
                assert (watched_value == wb_data);
            else
                assert (watched_value == (watch_rhs ? d_rhs : d_lhs));
        end
    end
end
