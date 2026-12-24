`include "risc_doom_muldiv_ops.vh"

// Bind the LSU witnesses after flattening. Core and LSU proofs together
// track each accepted operation through the physical response and WB queues.
wire [QUEUE_BITS - 1 : 0] f_lsu_head, f_lsu_tail, f_lsu_reply, f_lsu_serial;
wire [DATA_OUTSTANDING - 1 : 0] f_lsu_pending, f_lsu_waiting;
wire [DATA_OUTSTANDING - 1 : 0] f_lsu_misaligned, f_lsu_fault;
wire f_lsu_serializing;
wire [31 : 0] f_lsu_address[0 : DATA_OUTSTANDING - 1];

// An independent shift FIFO of decode PCs. The symbolic PC predicate yields
// order for every PC without replicating the core's full instruction queue.
localparam STAGES = 3 + DATA_OUTSTANDING;
localparam COUNT_BITS = $clog2(STAGES + 1);
reg [STAGES - 1 : 0] f_pcs;
reg [COUNT_BITS - 1 : 0] f_count;
(* anyconst *) reg [31 : 0] watched_pc;
wire push = d_ready && d_valid;
wire [COUNT_BITS - 1 : 0] after_pop = f_count - w_valid;
wire [STAGES - 1 : 0] shifted_pcs = w_valid ? f_pcs >> 1 : f_pcs;
wire [COUNT_BITS - 1 : 0] q_count = $countones(q_pending);
// In a deep configuration the FIFO starts at the MEM input. The stage
// transfer properties below prove the ordered decode-to-MEM prefix.
wire fifo_push = DEEP_SLOTS ? live && m_ready && m_input_valid : push;
wire [31 : 0] fifo_pc =
                  DEEP_SLOTS ? m_input_packet[PACKET_BITS - 1 -: 32] : d_pc;
wire f_iterative_idle;
// The separate one-edge proof connects these to the real fetch inputs
// before the pipeline induction replaces the decode packet.
wire f_stream_valid, f_irq_input, f_irq_defer;
wire f_commit_taken, f_commit_predicted;
wire [31 : 0] f_stream_pc;
(* keep *)
    wire f_bad_redirect =
             (f_irq_input != irq_external) ||
             (f_irq_defer != (m_issued || m_offer_held || lsu_busy)) ||
             (f_commit_taken != w_taken || f_commit_predicted != w_predicted) ||
             (f_stream_valid != (prediction_redirect || fetch_redirect)) ||
             ((prediction_redirect || fetch_redirect) &&
              (d_valid || f_stream_pc != (fetch_redirect ? fetch_target
                                                         : prediction_target)));

// A prediction that reaches MEM is always for a decoded direct transfer.
// JALR depends on a register and cannot inherit a stale direct target.
function f_predictable;
    input [3 : 0] cls, op;
    begin
        f_predictable =
            BRANCH_PREDICT != 0 &&
            (cls == `RD_CLASS_BRANCH ||
             (BTB_ENTRIES != 0 && cls == `RD_CLASS_JUMP && op == `RD_OP_JAL));
    end
endfunction

wire mem_word = m_op == `RISC_DOOM_LSU_WORD;
wire mem_half =
         m_op == `RISC_DOOM_LSU_HALF || m_op == `RISC_DOOM_LSU_HALF_UNSIGNED;
wire mem_fault = (mem_word && |m_value[1 : 0]) || (mem_half && m_value[0]);
wire [3 : 0] mem_lanes = mem_word ? 4'b1111 : mem_half ? 4'b0011 : 4'b0001;
wire bus_accept = dmem_req_valid && dmem_req_ready;
wire take_lsu = lsu_done && lsu_take;
wire wb_barrier =
         w_valid &&
         ((w_taken != w_predicted) || (w_taken && |w_value[1 : 0]) ||
          w_misaligned || w_access_fault || w_class == `RD_CLASS_ILLEGAL ||
          (w_class == `RD_CLASS_SYSTEM && w_op == `RD_OP_TRET));
reg past_valid = 0;

wire [QUEUE_BITS - 1 : 0] q_order[0 : DATA_OUTSTANDING];
wire [QUEUE_BITS - 1 : 0] lsu_order[0 : DATA_OUTSTANDING];
wire [DATA_OUTSTANDING : 0] older_barrier;
wire [DATA_OUTSTANDING : 0] older_faultable;
wire [DATA_OUTSTANDING - 1 : 0] f_memory;
reg [DATA_OUTSTANDING - 1 : 0] f_faultable;
reg [31 : 0] f_address[0 : DATA_OUTSTANDING - 1];
assign q_order[0] = q_head;
assign lsu_order[0] = f_lsu_head;
assign older_barrier[0] = wb_barrier;
assign older_faultable[0] = 0;

for (genvar i = 0; i < DATA_OUTSTANDING; i = i + 1)
begin : queue_order
    wire [QUEUE_BITS - 1 : 0] slot = q_order[i];
    wire [QUEUE_BITS - 1 : 0] lsu_slot = lsu_order[i];
    assign q_order[i + 1] = next_slot(slot);
    assign f_memory[i] = q_pending[slot] && q_memory[slot];
    assign lsu_order[i + 1] = f_memory[i] ? next_slot(lsu_slot) : lsu_slot;
    assign older_barrier[i + 1] =
               older_barrier[i] || (q_pending[slot] && q_barrier[slot]);
    assign older_faultable[i + 1] =
               older_faultable[i] || (f_memory[i] && f_faultable[slot]);

    always @(posedge clk)
        if (past_valid)
        begin
            assert (q_pending[slot] == (i < q_count));
            if (q_pending[slot])
            begin
                assert (f_pcs[i + w_valid] == (q_pc[slot] == watched_pc));
                if (q_predicted[slot])
                    assert (f_predictable(q_class[slot], q_op[slot]));
                if (q_taken[slot])
                    assert (q_class[slot] == `RD_CLASS_JUMP ||
                            q_class[slot] == `RD_CLASS_BRANCH);
                assert (q_memory[slot] == (q_class[slot] == `RD_CLASS_LOAD ||
                                           q_class[slot] == `RD_CLASS_STORE));
                assert (q_barrier[slot] ==
                        (q_taken[slot] || q_predicted[slot] ||
                         q_class[slot] == `RD_CLASS_ILLEGAL ||
                         (q_class[slot] == `RD_CLASS_SYSTEM &&
                          q_op[slot] != `RD_OP_CSRR)));
            end
            if (f_memory[i])
            begin
                assert (!older_barrier[i] && !older_faultable[i]);
                assert (f_lsu_pending[lsu_slot]);
                assert (f_lsu_address[lsu_slot] == f_address[slot]);
                assert (f_faultable[slot] ==
                        (f_lsu_serializing && f_lsu_serial == lsu_slot));
                if (f_lsu_misaligned[lsu_slot] || f_lsu_fault[lsu_slot])
                    assert (f_faultable[slot]);
            end
        end
end

if (BTB_ENTRIES != 0)
begin : verify_successor
    // The controller proof makes the fetched metadata arbitrary. Track the
    // actual instruction alongside it, independently of the table contents.
    reg expected_taken, speculated;
    reg [31 : 0] expected_target, guessed_target;
    wire direct = d_class == `RD_CLASS_JUMP && d_op == `RD_OP_JAL;
    wire backward = d_class == `RD_CLASS_BRANCH && d_immediate[31];
    wire on_path = d_class == `RD_CLASS_BRANCH && d_taken;
    always @(posedge clk)
    begin
        if (push)
        begin
            expected_taken <= (direct || (d_hit ? on_path : backward)) &&
                              d_immediate[1 : 0] == 0;
            expected_target <= d_pc + d_immediate;
            speculated <= d_taken;
            guessed_target <= d_next;
        end
        if (past_valid && x_valid)
        begin
            assert (x_predict == expected_taken);
            if (f_predictable(x_class, x_op))
                assert (x_value == expected_target);
            if (x_class == `RD_CLASS_JUMP && x_op == `RD_OP_JAL)
                assert (x_taken);
            if (x_prediction_sent)
                assert (!prediction_redirect);
            else if (expected_taken)
            begin
                assert (prediction_target == expected_target);
                assert (prediction_redirect ==
                        (!speculated || guessed_target != expected_target));
            end
            else
            begin
                assert (prediction_redirect == speculated);
                if (speculated)
                    assert (prediction_target == x_pc + 4);
            end
        end
    end

    // Two visits to the same PC can have different contents. Follow the
    // illegal-word bit separately so a squashed fault cannot reappear at WB.
    reg [STAGES - 1 : 0] illegal;
    wire incoming = DEEP_SLOTS ? !deep_active && x_class == `RD_CLASS_ILLEGAL
                               : d_class == `RD_CLASS_ILLEGAL;
    always @(posedge clk)
    begin
        if (reset || flush || halted)
            illegal <= 0;
        else
            illegal <=
                (w_valid ? illegal >> 1 : illegal) |
                ({{STAGES - 1{1'b0}}, fifo_push && incoming} << after_pop);
        if (past_valid)
        begin
            assert ((illegal >> f_count) == 0);
            if (w_valid)
                assert (illegal[0] == (w_class == `RD_CLASS_ILLEGAL));
            if (m_valid)
                assert (illegal[q_count + w_valid] ==
                        (m_class == `RD_CLASS_ILLEGAL));
            if (DEEP_SLOTS == 0 && x_valid)
                assert (illegal[q_count + w_valid + m_valid] ==
                        (x_class == `RD_CLASS_ILLEGAL));
        end
    end
    for (genvar j = 0; j < DATA_OUTSTANDING; j = j + 1)
    begin : check_fault
        wire [QUEUE_BITS - 1 : 0] slot = q_order[j];
        always @(posedge clk)
            if (past_valid && q_pending[slot])
                assert (illegal[j + w_valid] ==
                        (q_class[slot] == `RD_CLASS_ILLEGAL));
    end
end

// Prove the optional divide lane one edge at a time. An ordinary packet
// can bypass it only when it is empty. Each accepted divide therefore
// reaches MEM in order across any number of bubbles or stalls.
if (DEEP_SLOTS > 0)
begin : check_divide_stages
    localparam LAST = DEEP_SLOTS - 1;
    wire [DEEP_SLOTS - 1 : 0] f_unit_valid;
    wire [3 : 0] f_operation[0 : LAST];
    always @(posedge clk)
        if (past_valid)
        begin
            assert (f_unit_valid == deep_valid);
            assert (divide_result_valid == (live && deep_valid[LAST]));
            if ($past(!live))
                assert (!x_valid);
            else if ($past(x_ready))
            begin
                assert (x_valid == $past(push));
                if (x_valid)
                    assert (x_pc == $past(d_pc));
            end
            else
                assert (x_valid && x_pc == $past(x_pc));
            assert (deep_launch ==
                    (live && x_valid && x_ready && x_deep_divide));
            if (deep_active)
            begin
                assert (fifo_push == (deep_step && deep_valid[LAST]));
                if (fifo_push)
                    assert (m_input_packet == {deep_pc[LAST], deep_rd[LAST],
                                               `RD_CLASS_EXT, f_operation[LAST],
                                               37'b0});
                if (live && x_valid && x_ready)
                    assert (deep_launch);
            end
            else
            begin
                assert (fifo_push ==
                        (live && x_valid && x_ready && !deep_launch));
                if (fifo_push)
                    assert (fifo_pc == x_pc);
            end
            if ($past(fifo_push))
            begin
                assert (m_valid && m_pc == $past(fifo_pc));
                if ($past(deep_active))
                    assert ({m_rd, m_class, m_op} ==
                            $past({deep_rd[LAST], `RD_CLASS_EXT,
                                   f_operation[LAST]}));
            end
        end
    for (genvar i = 0; i < DEEP_SLOTS; i = i + 1)
    begin : packet
        // An arbitrary induction state must obey the same opcode invariant
        // in every occupied stage as the decode packet which launched it.
        always @(posedge clk)
            if (past_valid && deep_valid[i])
                assert (f_operation[i][2] &&
                        ((ENABLE_MULDIV && f_operation[i] < 8) ||
                         (ENABLE_DFIX &&
                          f_operation[i] == `RISC_DOOM_MULDIV_FIXDIV)));
        wire input_valid;
        wire [31 : 0] input_pc;
        wire [4 : 0] input_rd;
        wire [3 : 0] input_operation;
        if (i == 0)
        begin
            assign input_valid = deep_launch;
            assign input_pc = x_pc;
            assign input_rd = x_rd;
            assign input_operation = x_op;
        end
        else
        begin
            assign input_valid = deep_valid[i - 1];
            assign input_pc = deep_pc[i - 1];
            assign input_rd = deep_rd[i - 1];
            assign input_operation = f_operation[i - 1];
        end
        always @(posedge clk)
            if (past_valid)
            begin
                if ($past(!live))
                    assert (!deep_valid[i]);
                else if ($past(deep_step))
                begin
                    assert (deep_valid[i] == $past(input_valid));
                    if (deep_valid[i])
                        assert ({deep_pc[i], deep_rd[i], f_operation[i]} ==
                                $past({input_pc, input_rd, input_operation}));
                end
                else
                begin
                    assert (deep_valid[i] == $past(deep_valid[i]));
                    if (deep_valid[i])
                        assert (
                            {deep_pc[i], deep_rd[i], f_operation[i]} ==
                            $past({deep_pc[i], deep_rd[i], f_operation[i]}));
                end
            end
    end
end

(* anyconst *) reg watch_rhs;
wire [4 : 0] watched_src = watch_rhs ? source_b : source_a;
wire [33 : 0] watched_operand = watch_rhs ? rhs : lhs;
wire [31 : 0] watched_value = watched_operand[31 : 0];
reg q_writer_found;
reg [QUEUE_BITS - 1 : 0] q_writer;
integer age;
always @*
begin
    q_writer_found = 0;
    q_writer = 0;
    for (age = DATA_OUTSTANDING - 1; age >= 0; age = age - 1)
        if (!q_writer_found && watched_src != 0 && q_pending[q_order[age]] &&
            q_rd[q_order[age]] == watched_src)
        begin
            q_writer_found = 1;
            q_writer = q_order[age];
        end
end

always @(posedge clk)
begin
    past_valid <= 1;
    if (!past_valid)
        assume (reset);
    // Guaranteed-success requests cannot report an access fault. Ignore
    // unsolicited replies when no memory operation awaits a response.
    if (past_valid && !reset && dmem_rsp_valid && dmem_rsp_fault &&
        f_lsu_waiting[f_lsu_reply])
        assume (f_lsu_serializing && f_lsu_reply == f_lsu_serial);

    if (reset || flush || halted)
    begin
        f_count <= 0;
        f_pcs <= 0;
    end
    else
    begin
        f_count <= after_pop + fifo_push;
        f_pcs <= shifted_pcs |
                 ({{STAGES - 1{1'b0}}, (fifo_push && fifo_pc == watched_pc)}
                  << after_pop);
    end
    if (q_push)
    begin
        f_faultable[q_tail] <= mem_fault || dmem_req_can_fault;
        f_address[q_tail] <= m_value;
    end

    if (past_valid)
    begin
        assert (f_count ==
                (DEEP_SLOTS == 0 && x_valid) + m_valid + q_count + w_valid);
        assert ((f_pcs >> f_count) == 0);
        assert (q_head < DATA_OUTSTANDING && q_tail == q_order[q_count]);
        assert (f_lsu_head < DATA_OUTSTANDING && f_lsu_tail < DATA_OUTSTANDING);
        assert (f_lsu_tail == lsu_order[DATA_OUTSTANDING]);
        assert ($countones(f_memory) == $countones(f_lsu_pending));
        assert (!(|(f_lsu_waiting & ~f_lsu_pending)));
        assert (f_lsu_serializing == older_faultable[DATA_OUTSTANDING]);
        assert (lsu_busy == (|f_memory));
        if (!lsu_busy)
            assert (!lsu_done);
        if (w_valid)
            assert (f_pcs[0] == (w_pc == watched_pc));
        if (m_valid)
            assert (f_pcs[q_count + w_valid] == (m_pc == watched_pc));
        if (DEEP_SLOTS == 0 && x_valid)
            assert (f_pcs[q_count + w_valid + m_valid] == (x_pc == watched_pc));

        if (reset || halted || flush)
            assert (!push && !issue_valid && !ext_valid && !dmem_req_valid);
        if (!reset)
            assert (m_ready == (!m_valid || m_done));
        if (reset || halted)
            assert (!wb_write && !retire_valid);
        if (wb_write)
            assert (w_valid && wb_rd != 0 && retire_valid);
        if (flush)
            assert (!lsu_busy && !m_offer_held && !m_issued);
        if (wb_barrier)
            assert (!lsu_busy && !m_offer_held && !m_issued);
        if (wb_barrier || q_blocks_issue)
            assert (!issue_valid && !dmem_req_valid);
        if (w_valid && !reset && !halted && w_taken != w_predicted)
            assert (flush && !q_push && !q_pop && !direct_w);
        // Carry the resolved direction and the *verified* prediction
        // together, whether the transfer bypasses or enters the queue.
        if ($past(live && m_ready && m_input_valid))
        begin
            assert (m_valid);
            if ($past(deep_active))
                assert (!m_predicted && !m_taken);
            else
            begin
                assert ({m_taken, m_predicted} == $past({x_taken, x_predict}));
                if ($past(x_taken || x_predict))
                    assert (m_value == $past(x_value));
            end
        end
        if ($past(live && m_valid && !m_ready))
            assert ({m_taken, m_predicted, m_value} ==
                    $past({m_taken, m_predicted, m_value}));
        if ($past(q_push))
        begin
            assert ({q_taken[$past(q_tail)], q_predicted[$past(q_tail)]} ==
                    $past({m_taken, m_predicted}));
            if ($past(m_taken || m_predicted))
                assert (q_value[$past(q_tail)] == $past(m_value));
        end
        if ($past(q_pop))
        begin
            assert ({w_taken, w_predicted} ==
                    $past({q_taken[q_head], q_predicted[q_head]}));
            if ($past(q_taken[q_head] || q_predicted[q_head]))
                assert (w_value == $past(q_value[q_head]));
        end
        if ($past(direct_w))
        begin
            assert ({w_taken, w_predicted} == $past({m_taken, m_predicted}));
            if ($past(m_taken || m_predicted))
                assert (w_value == $past(m_value));
        end
        if ($past(flush))
            assert (!x_valid && !m_valid && !q_busy && !w_valid && !lsu_busy);
        if (dmem_req_valid)
        begin
            assert (live && m_valid && m_memory && !mem_fault &&
                    !q_blocks_issue && !wb_barrier &&
                    (!irq_waiting || m_offer_held));
            assert (dmem_req_write == m_store);
            assert (dmem_req_addr == {m_value[31 : 2], 2'b00});
            assert (dmem_req_mask == (mem_lanes << m_value[1 : 0]));
            assert (dmem_req_data == (m_store_data << {m_value[1 : 0], 3'b0}));
        end
        if (!reset && $past(dmem_req_valid && !dmem_req_ready))
        begin
            assert (dmem_req_valid && m_offer_held);
            assert ({dmem_req_addr, dmem_req_write, dmem_req_mask,
                     dmem_req_data} == $past({dmem_req_addr, dmem_req_write,
                                              dmem_req_mask, dmem_req_data}));
        end
        if (bus_accept)
            assert (lsu_accepted && q_push && !q_full);
        if (q_push && m_memory)
            assert (lsu_accepted && (bus_accept || mem_fault));
        if (q_pop && q_head_memory)
        begin
            assert (take_lsu && lsu_addr == f_address[q_head]);
            if (lsu_access_fault || lsu_misaligned)
                assert (f_faultable[q_head] && !bus_accept);
        end
        if ($past(take_lsu))
        begin
            assert (w_valid);
            assert ({w_pc, w_rd, w_class} ==
                    $past({q_pc[q_head], q_rd[q_head], q_class[q_head]}));
            assert ({w_misaligned, w_access_fault} ==
                    $past({lsu_misaligned, lsu_access_fault}));
            if (w_misaligned || w_access_fault)
            begin
                assert (w_value == $past(lsu_addr));
                assert (!retire_valid && !wb_write);
            end
            else
                assert (w_value == $past(load_result));
        end
        if ($past(reset))
            assert (!w_valid && w_pc == RESET_PC && !lsu_busy);
        else if ($past(redirect_valid))
            assert (!w_valid && w_pc == $past(redirect_pc));
        else if ($past(live && retire_valid && !q_pop && !direct_w))
            assert (!w_valid &&
                    w_pc == $past(w_taken ? w_value : w_pc + 32'd4));
        else if (!$past(live && (q_pop || direct_w)))
            assert (w_pc == $past(w_pc));

        // A single-credit queue never retains a non-memory instruction.
        if (DATA_OUTSTANDING == 1)
        begin
            assert (q_head == 0 && q_tail == 0 && !q_blocks_issue);
            if (q_busy)
                assert (q_head_memory && !m_done);
            if (m_valid && m_memory)
                assert (!m_taken && !m_predicted);
            if (q_push)
                assert (m_memory && !m_taken && !m_predicted &&
                        m_class != `RD_CLASS_ILLEGAL &&
                        m_class != `RD_CLASS_SYSTEM);
            if (x_valid || m_valid || q_busy)
                assert (x_load_slot == 0);
        end
        // Without prediction, taken control transfers flush WB. Prediction
        // and repair state never become valid in any downstream stage.
        if (BRANCH_PREDICT == 0)
        begin
            assert (!prediction_redirect && !x_prediction_sent);
            if (x_valid)
                assert (!x_predict);
            if (m_valid)
                assert (!m_predicted);
            if (w_valid)
                assert (!w_predicted);
            if (live && retire_valid)
                assert (!w_taken);
        end

        if (x_valid && x_predict)
            assert (f_predictable(x_class, x_op) &&
                    prediction_target[1 : 0] == x_pc[1 : 0]);
        if ($past(live && x_valid && !x_ready && prediction_redirect))
            assert (x_prediction_sent);
        if (m_valid && m_predicted)
            assert (f_predictable(m_class, m_op));
        if (m_valid && m_taken)
            assert (m_class == `RD_CLASS_JUMP || m_class == `RD_CLASS_BRANCH);
        if (w_valid && w_predicted)
            assert (f_predictable(w_class, w_op));
        if (w_valid && w_taken)
            assert (w_class == `RD_CLASS_JUMP || w_class == `RD_CLASS_BRANCH);
        if (x_valid && x_class == `RD_CLASS_LOAD)
            assert (x_op < 5 || x_indexed_load);
        if (x_valid && x_class == `RD_CLASS_STORE)
            assert (x_op < 3);
        if (m_valid && m_class == `RD_CLASS_LOAD)
            assert (m_op < 5);
        if (m_valid && m_class == `RD_CLASS_STORE)
            assert (m_op < 3);
        if (d_indexed_load)
            assert (source_a == d_rs1 && source_b == d_rs2);
        if (x_valid && x_indexed_load)
            assert (x_value == x_operand_a + x_operand_b);
        if ($past(live && x_valid && x_operands_ready && x_ready &&
                  x_indexed_load))
            assert (m_valid && m_class == `RD_CLASS_LOAD &&
                    m_op == `RISC_DOOM_LSU_BYTE_UNSIGNED);
        if (x_valid && x_class == `RD_CLASS_SPOT)
            assert (ENABLE_DSPOT && x_value == {20'b0, x_operand_a[15 : 10],
                                                x_operand_a[31 : 26]});

        if (x_valid && x_class == `RD_CLASS_EXT)
            assert ((ENABLE_MULDIV && x_op < 8) ||
                    (ENABLE_DFIX && (x_op == `RISC_DOOM_MULDIV_FIXMUL ||
                                     x_op == `RISC_DOOM_MULDIV_FIXDIV)));
        if (m_valid && m_extension)
            assert ((ENABLE_MULDIV && m_op < 8) ||
                    (ENABLE_DFIX && (m_op == `RISC_DOOM_MULDIV_FIXMUL ||
                                     m_op == `RISC_DOOM_MULDIV_FIXDIV)));
        if (m_issued)
            assert (m_valid && m_extension && !w_valid && !q_busy && !flush);
        if (ext_done)
            assert (m_issued);
        if (!ENABLE_MULTICYCLE || (PIPELINED_MULTIPLY && DIVIDER == 1))
            assert (!m_issued && !ext_valid && !ext_accepted && !ext_done);
        else if (!reset)
        begin
            assert (f_iterative_idle == (!m_issued || ext_done));
            assert (ext_ready ==
                    (f_iterative_idle &&
                     (m_op[2] ? DIVIDER == 0 : !PIPELINED_MULTIPLY)));
        end
        if (ext_valid)
            assert (!m_issued && !issue_valid && !flush && !halted && !q_busy);
        if ($past(ext_accepted))
            assert (m_valid && m_extension && m_issued);
        if ($past(live && m_valid && m_extension && !ext_done))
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

        if (live && x_valid && (x_defer_a || x_defer_b))
        begin
            assert (q_pending[x_load_slot] &&
                    q_class[x_load_slot] == `RD_CLASS_LOAD);
            if (x_operands_ready)
            begin
                assert (x_load_ready && take_lsu);
                if (x_defer_a)
                    assert (x_operand_a == load_result);
                if (x_defer_b)
                    assert (x_operand_b == load_result);
            end
        end
        if (FORWARDING == 0 || LOAD_USE == 0)
        begin
            assert (!lhs[33] && !rhs[33]);
            assert (!x_defer_a && !x_defer_b && x_operands_ready);
        end
        if (LOAD_USE == 0)
        begin
            assert (!m_defer_load);
            // An accepted load cannot supply decode until its reply. A
            // younger EX producer of the same register takes precedence.
            if (watched_src != 0 && m_valid && m_class == `RD_CLASS_LOAD &&
                watched_src == m_rd && !(x_valid && watched_src == x_rd))
                assert (watched_operand[32] && !push);
        end
        if (FORWARDING == 0)
        begin
            if (watched_src != 0 &&
                ((x_valid && watched_src == x_rd) ||
                 (m_valid && watched_src == m_rd) || q_writer_found ||
                 (wb_write && watched_src == wb_rd)))
                assert (watched_operand[32] && !push);
        end
        if (fifo_push)
            assert (f_count < STAGES || w_valid);
        if (push)
        begin
            if (watch_rhs ? deep_pending_b : deep_pending_a)
                assert (x_valid && x_rd == watched_src && x_early_result);
            if (watched_src != 0 && x_valid && watched_src == x_rd)
            begin
                assert (x_early_result && x_operands_ready &&
                        !watched_operand[33]);
                assert (watched_value == x_value);
            end
            else if (watched_src != 0 && m_valid && watched_src == m_rd)
            begin
                assert (watched_operand[33] == m_defer_load);
                assert (m_integer_ready || m_defer_load);
                if (!m_defer_load)
                    assert (watched_value == m_integer_value);
            end
            else if (q_writer_found)
            begin
                assert (!watched_operand[33]);
                if (q_memory[q_writer])
                    assert (q_writer == q_head && q_load_ready &&
                            watched_value == load_result);
                else
                    assert (q_integer[q_writer] &&
                            watched_value == q_value[q_writer]);
            end
            else if (wb_write && watched_src == wb_rd)
                assert (watched_value == wb_data && !watched_operand[33]);
            else
                assert (watched_value == (watch_rhs ? d_rhs : d_lhs) &&
                        !watched_operand[33]);
        end
        if ($past(push && (lhs[33] || rhs[33])))
            assert (x_load_slot == $past(q_tail));
    end
end
