// Reference FIFO of accepted decode PCs. Track a symbolic PC predicate,
// sufficient for order for every possible PC, without a wide FIFO mux.
(* anyconst *) reg [31 : 0] watched_pc;
reg [2 : 0] entries;
reg [1 : 0] count;
wire pop = w_valid;
wire push = d_ready && d_valid;
wire [1 : 0] after_pop = count - pop;
wire [2 : 0] shifted = pop ? (entries >> 1) : entries;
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
            assert (!push && !issue_valid && !dmem_req_valid);
        end
        if (reset || halted)
            assert (!wb_write && !retire_valid);
        if (wb_write)
            assert (w_valid && wb_rd != 0 && retire_valid);
        if (dmem_req_valid || lsu_done)
            assert (m_valid && m_memory && m_issued && !w_valid);
        if (!reset)
            assert (m_issued == !issue_ready);
        if (x_valid && x_class == `RD_CLASS_LOAD)
            assert (x_op < 5);
        if (x_valid && x_class == `RD_CLASS_STORE)
            assert (x_op < 3);
        if (m_valid && m_class == `RD_CLASS_LOAD)
            assert (m_op < 5);
        if (m_valid && m_class == `RD_CLASS_STORE)
            assert (m_op < 3);
        if (m_issued)
            assert (m_valid && m_memory && !w_valid);
        if (issue_valid)
        begin
            assert (m_store ? m_op < 3 : m_op < 5);
            assert (!m_issued && !flush && !halted);
        end
        if (push)
        begin
            assert (count < 3 || pop);
            if (d_uses_a && d_rs1 != 0)
                assert (!(x_valid && x_rd == d_rs1 ||
                          m_valid && m_rd == d_rs1 ||
                          w_valid && w_rd == d_rs1));
            if (d_uses_b && d_rs2 != 0)
                assert (!(x_valid && x_rd == d_rs2 ||
                          m_valid && m_rd == d_rs2 ||
                          w_valid && w_rd == d_rs2));
        end
    end
end
