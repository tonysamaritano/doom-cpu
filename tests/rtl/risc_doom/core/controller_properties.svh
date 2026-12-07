`include "risc_doom_lsu_ops.vh"
`include "risc_doom_muldiv_ops.vh"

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
wire mem_word = m_op == `RISC_DOOM_LSU_WORD;
wire mem_half =
         m_op == `RISC_DOOM_LSU_HALF || m_op == `RISC_DOOM_LSU_HALF_UNSIGNED;
wire mem_fault = (mem_word && |m_value[1 : 0]) || (mem_half && m_value[0]);
wire [3 : 0] mem_lanes = mem_word ? 4'b1111 : mem_half ? 4'b0011 : 4'b0001;
wire held_memory = m_valid && m_memory && m_issued;
wire bus_accept = dmem_req_valid && dmem_req_ready;
// Track bus acceptance separately from the core-to-LSU issue handshake.
reg bus_pending;
reg past_valid = 0;
always @(posedge clk)
begin
    past_valid <= 1;
    if (!past_valid)
        assume (reset);
    if (reset || lsu_done)
        bus_pending <= 0;
    else if (bus_accept)
        bus_pending <= 1;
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
        if (!reset)
        begin
            assert (lsu_accepted == (live && m_valid && m_memory && !m_issued));
            if (bus_pending)
                assert (held_memory && !mem_fault && !dmem_req_valid);
            assert (dmem_req_valid ==
                    (!mem_fault &&
                     (lsu_accepted || (held_memory && !bus_pending))));
            assert (lsu_done ==
                    (held_memory &&
                     (mem_fault || (bus_pending && dmem_rsp_valid))));
            if (held_memory)
                assert (lsu_misaligned == mem_fault);
        end
        if (dmem_req_valid)
            assert (live && m_valid && m_memory);
        if (dmem_req_valid || (!reset && held_memory))
        begin
            assert (dmem_req_write == m_store);
            assert (dmem_req_addr == {m_value[31 : 2], 2'b00});
            assert (dmem_req_mask == (mem_lanes << m_value[1 : 0]));
            assert (dmem_req_data == (m_store_data << {m_value[1 : 0], 3'b0}));
        end
        if (!reset && $past(dmem_req_valid && !dmem_req_ready))
        begin
            assert (dmem_req_valid && m_issued);
            assert ({dmem_req_addr, dmem_req_write, dmem_req_mask,
                     dmem_req_data} == $past({dmem_req_addr, dmem_req_write,
                                              dmem_req_mask, dmem_req_data}));
        end
        if (lsu_done)
        begin
            assert (held_memory && !w_valid);
            if (m_store || mem_fault)
                assert (load_result == 0);
        end
        if ($past(live && lsu_done))
        begin
            assert (w_valid && w_misaligned == $past(mem_fault));
            assert ({w_pc, w_rd, w_class} == $past({m_pc, m_rd, m_class}));
            if (!w_misaligned)
                assert (w_value == $past(load_result));
        end
        if (ext_done)
            assert (m_valid && m_extension && m_issued && !w_valid);
        if (ENABLE_MULTICYCLE && !reset)
            assert (ext_ready == (!(m_extension && m_issued) || ext_done));
        if (!reset)
            assert (issue_ready == !(m_memory && m_issued));
        if (x_valid && x_class == `RD_CLASS_LOAD)
            assert (x_op < 5 || x_indexed_load);
        if (x_valid && x_class == `RD_CLASS_STORE)
            assert (x_op < 3);
        if (m_valid && m_class == `RD_CLASS_LOAD)
            assert (m_op < 5);
        if (m_valid && m_class == `RD_CLASS_STORE)
            assert (m_op < 3);
        if (x_valid && x_class == `RD_CLASS_EXT)
            assert ((ENABLE_MULDIV && x_op < 8) ||
                    (ENABLE_DFIX && (x_op == `RISC_DOOM_MULDIV_FIXMUL ||
                                     x_op == `RISC_DOOM_MULDIV_FIXDIV)));
        if (m_valid && m_extension)
            assert ((ENABLE_MULDIV && m_op < 8) ||
                    (ENABLE_DFIX && (m_op == `RISC_DOOM_MULDIV_FIXMUL ||
                                     m_op == `RISC_DOOM_MULDIV_FIXDIV)));
        if (d_indexed_load)
            assert (source_a == d_rs1 && source_b == d_rs2);
        if (x_valid && x_indexed_load)
            assert (x_value == x_lhs + x_rhs);
        if ($past(live && x_valid && m_ready && x_indexed_load))
            assert (m_valid && m_class == `RD_CLASS_LOAD &&
                    m_op == `RISC_DOOM_LSU_BYTE_UNSIGNED);
        if (x_valid && x_class == `RD_CLASS_SPOT)
            assert (ENABLE_DSPOT &&
                    x_value == {20'b0, x_lhs[15 : 10], x_lhs[31 : 26]});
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
                assert (x_early_result);
                assert (watched_value == x_value);
            end
            else if (watched_src != 0 && m_valid && watched_src == m_rd)
            begin
                assert (m_early_result || m_load_ready ||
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
