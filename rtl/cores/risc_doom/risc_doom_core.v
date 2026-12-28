`include "risc_doom_decode.vh"
`include "risc_doom_lsu_ops.vh"

module risc_doom_core
    #(parameter [31 : 0] RESET_PC = 0, RESET_TRAP_VECTOR = 32'h100)
    (input wire clk, reset, irq_external,
     output wire imem_req_valid,
     input wire imem_req_ready,
     output wire [31 : 0] imem_req_addr,
     input wire imem_rsp_valid,
     input wire [31 : 0] imem_rsp_data,

     output wire dmem_req_valid, dmem_req_write,
     input wire dmem_req_ready, dmem_req_can_fault,
     output wire [31 : 0] dmem_req_addr, dmem_req_data,
     output wire [3 : 0] dmem_req_mask,
     input wire dmem_rsp_valid, dmem_rsp_fault,
     input wire [31 : 0] dmem_rsp_data,

     output wire retire_valid, wb_write, halted,
     output wire [31 : 0] retire_pc, wb_data,
     output wire [4 : 0] wb_rd);
    localparam integer ICACHE_INDEX_BITS = `RISC_DOOM_UARCH_ICACHE_INDEX_BITS;
    localparam integer DATA_OUTSTANDING = `RISC_DOOM_UARCH_DATA_OUTSTANDING;
    localparam integer BTB_ENTRIES = `RISC_DOOM_UARCH_BRANCH_TARGET_BUFFER;
`ifdef RISC_DOOM_ENABLE_MULDIV
    localparam ENABLE_MULDIV = 1;
`else
    localparam ENABLE_MULDIV = 0;
`endif
`ifdef RISC_DOOM_ENABLE_DFIX
    localparam ENABLE_DFIX = 1;
`else
    localparam ENABLE_DFIX = 0;
`endif
`ifdef RISC_DOOM_ENABLE_DSPOT
    localparam ENABLE_DSPOT = 1;
`else
    localparam ENABLE_DSPOT = 0;
`endif
`ifdef RISC_DOOM_ENABLE_DLBUX
    localparam ENABLE_DLBUX = 1;
`else
    localparam ENABLE_DLBUX = 0;
`endif
    localparam ENABLE_MULTICYCLE = ENABLE_MULDIV || ENABLE_DFIX;

    wire flush, redirect_valid, irq_waiting;
    wire flush_pending, irq_pending;
    wire fetch_redirect, prediction_redirect;
    wire [31 : 0] prediction_target;
    wire [31 : 0] redirect_pc, fetch_target;

    // The fetch unit's held packet is the IF/ID register.
    wire d_valid, d_ready;
    wire lookup_hit, lookup_taken, lookup_advance, d_hit, d_taken;
    wire [31 : 2] lookup_pc, lookup_target;
    wire [31 : 0] d_next;
    wire [31 : 0] d_pc, d_instruction, d_immediate;
    wire fetch_req, fetch_ready, fetch_response;
    wire [31 : 0] fetch_addr, fetch_data;
    generate
        if (ICACHE_INDEX_BITS != 0)
        begin : cached
            instruction_cache #(.INDEX_BITS(ICACHE_INDEX_BITS))
                icache(.clk(clk),
                       .reset(reset),
                       .req_valid(fetch_req),
                       .req_ready(fetch_ready),
                       .req_addr(fetch_addr),
                       .rsp_valid(fetch_response),
                       .rsp_data(fetch_data),
                       .mem_valid(imem_req_valid),
                       .mem_ready(imem_req_ready),
                       .mem_addr(imem_req_addr),
                       .mem_rsp_valid(imem_rsp_valid),
                       .mem_rsp_data(imem_rsp_data));
        end
        else
        begin : uncached
            assign imem_req_valid = fetch_req,
                   imem_req_addr = fetch_addr;
            assign fetch_ready = imem_req_ready,
                   fetch_response = imem_rsp_valid,
                   fetch_data = imem_rsp_data;
        end
    endgenerate
    localparam PIPELINED_FETCH = `RISC_DOOM_UARCH_FETCH;
    localparam REDIRECT_OFFER = `RISC_DOOM_UARCH_REDIRECT_OFFER;
    risc_doom_fetch #(.RESET_PC(RESET_PC),
                      .PREDICTION(BTB_ENTRIES != 0),
                      .DEPTH(`RISC_DOOM_UARCH_FETCH_DEPTH),
                      .SKID(`RISC_DOOM_UARCH_FETCH_SKID),
                      .PIPELINED(PIPELINED_FETCH),
                      .REDIRECT_OFFER(REDIRECT_OFFER))
        fetch(.clk(clk),
              .reset(reset),
              .redirect_valid(fetch_redirect || prediction_redirect),
              .redirect_pc(fetch_redirect ? fetch_target : prediction_target),
              .lookup_hit(lookup_hit),
              .lookup_taken(lookup_taken),
              .lookup_target(lookup_target),
              .lookup_pc(lookup_pc),
              .lookup_advance(lookup_advance),
              .out_hit(d_hit),
              .out_taken(d_taken),
              .out_next(d_next),
              .req_valid(fetch_req),
              .req_ready(fetch_ready),
              .req_addr(fetch_addr),
              .rsp_valid(fetch_response),
              .rsp_data(fetch_data),
              .out_valid(d_valid),
              .out_ready(d_ready),
              .out_pc(d_pc),
              .out_instruction(d_instruction));
    wire [3 : 0] d_class, d_op;
    wire [4 : 0] d_rd, d_rs1, d_rs2;
    wire extension_claim;
    wire [3 : 0] extension_operation;
    risc_doom_decode #(.ENABLE_EXTENSION(ENABLE_MULDIV),
                       .ENABLE_DFIX(ENABLE_DFIX),
                       .ENABLE_DSPOT(ENABLE_DSPOT),
                       .ENABLE_DLBUX(ENABLE_DLBUX))
        decode(.instruction(d_instruction),
               .extension_claim(extension_claim),
               .extension_operation(extension_operation),
               .unit_class(d_class),
               .operation(d_op),
               .rd(d_rd),
               .rs1(d_rs1),
               .rs2(d_rs2),
               .immediate(d_immediate));
    wire [31 : 0] d_lhs, d_rhs;
    risc_doom_regfile regfile(.clk(clk),
                              .write_enable(wb_write),
                              .rd(wb_rd),
                              .write_data(wb_data),
                              .rs1(d_rs1),
                              .rs2(d_rs2),
                              .lhs(d_lhs),
                              .rhs(d_rhs));

    wire d_csr_write = d_class == `RD_CLASS_SYSTEM && d_op == `RD_OP_CSRW;
    wire d_uses_a, d_uses_b, d_writes;
    wire regular_uses_a, regular_uses_b, regular_writes;
    wire base_uses_a =
             d_class == `RD_CLASS_ALU || d_class == `RD_CLASS_ALUI ||
             d_class == `RD_CLASS_BRANCH || d_class == `RD_CLASS_LOAD ||
             d_class == `RD_CLASS_STORE ||
             (d_class == `RD_CLASS_JUMP && d_op == `RD_OP_JALR) || d_csr_write;
    wire base_uses_b = d_class == `RD_CLASS_ALU ||
                       d_class == `RD_CLASS_BRANCH ||
                       d_class == `RD_CLASS_STORE;
    wire base_writes = d_class == `RD_CLASS_ALU || d_class == `RD_CLASS_ALUI ||
                       d_class == `RD_CLASS_UPPER ||
                       d_class == `RD_CLASS_JUMP || d_class == `RD_CLASS_LOAD ||
                       (d_class == `RD_CLASS_SYSTEM && d_op == `RD_OP_CSRR);
    wire d_needs_word = d_class == `RD_CLASS_ILLEGAL ||
                        (d_class == `RD_CLASS_SYSTEM && d_op == `RD_OP_TRET);

    reg x_valid, m_valid, w_valid;
    reg [4 : 0] x_rd, m_rd, w_rd;
    wire [4 : 0] source_a = d_uses_a ? d_rs1 : 5'd0;
    wire [4 : 0] source_b = d_uses_b ? d_rs2 : 5'd0;
    reg [31 : 0] x_pc, x_lhs, x_rhs, x_immediate;
    reg [3 : 0] x_class, x_op;
    wire [31 : 0] x_value, x_operand_a, x_operand_b;
    wire x_taken;
    risc_doom_core_ex #(.ENABLE_DSPOT(ENABLE_DSPOT),
                        .JAL_TARGET(BTB_ENTRIES != 0),
                        .ENABLE_DLBUX(ENABLE_DLBUX))
        execute(.unit_class(x_class),
                .operation(x_op),
                .pc(x_pc),
                .lhs(x_operand_a),
                .rhs(x_operand_b),
                .immediate(x_immediate),
                .value(x_value),
                .taken(x_taken));

    reg [31 : 0] m_pc, m_value, m_store_data;
    reg [3 : 0] m_class, m_op;
    reg [2 : 0] m_csr;
    // The registered decode decision can steer fetch even if EX waits for
    // an operand. A stalled EX packet redirects once.
    localparam BRANCH_PREDICT = `RISC_DOOM_UARCH_BRANCH_PREDICT;
    wire d_predict, d_absolute, x_redirect;
    wire [31 : 0] d_target = d_pc + d_immediate;
    reg x_predict, x_prediction_sent;
    assign prediction_redirect = x_valid && x_redirect && !x_prediction_sent;
    generate
        if (BTB_ENTRIES != 0)
        begin : check_prediction
            wire jal = d_class == `RD_CLASS_JUMP && d_op == `RD_OP_JAL;
            assign d_absolute = d_class == `RD_CLASS_BRANCH || jal;
            assign d_predict = (jal || (d_class == `RD_CLASS_BRANCH &&
                                        (d_hit ? d_taken : d_immediate[31]))) &&
                               d_immediate[1 : 0] == 0;

            // Validate the successor for every instruction, including a
            // non-branch at a previously trained PC. Register the repair so
            // the target comparison is off the fetch control path.
            // For A+B=C, A^B^C gives each bit's required carry-in.
            // Check against the preceding bit's carry-out in parallel.
            wire [31 : 0] carry_in = d_pc ^ d_immediate ^ d_next;
            wire [31 : 0] carry_out = (d_pc & d_immediate) |
                                      ((d_pc | d_immediate) & ~d_next);
            wire target_match = carry_in == (carry_out << 1);
            reg repair;
            reg [31 : 0] successor;
            always @(posedge clk)
                if (x_ready && d_valid)
                begin
                    repair <=
                        (d_predict != d_taken) || (d_predict && !target_match);
                    successor <= d_predict ? d_target : d_pc + 4;
                end
            assign x_redirect = repair;
            assign prediction_target = successor;
        end
        else
        begin : static_prediction
            assign d_absolute = d_class == `RD_CLASS_BRANCH;
            assign x_redirect = x_predict;
            assign prediction_target = x_immediate;
            if (BRANCH_PREDICT != 0)
            begin : with_prediction
                assign d_predict = d_class == `RD_CLASS_BRANCH &&
                                   d_immediate[31] && d_immediate[1 : 0] == 0;
            end
            else
            begin : without_prediction
                assign d_predict = 1'b0;
            end
        end
    endgenerate
    reg m_predicted, w_predicted;
    reg m_taken, m_issued, m_offer_held;
    wire m_store = m_class == `RD_CLASS_STORE;
    wire m_memory = m_store || m_class == `RD_CLASS_LOAD;
    wire active = !halted && !flush_pending;
    wire live = !reset && !halted && !flush;
    wire issue_available;
    wire issue_ready, lsu_busy, lsu_done, lsu_misaligned, lsu_access_fault;
    wire [31 : 0] load_result, lsu_addr;
    wire [31 : 0] q_memory_value = (lsu_misaligned || lsu_access_fault)
                                       ? lsu_addr
                                       : load_result;
    wire m_can_issue = active && m_valid && !m_issued;
    // MEM offers registered addresses. The retirement queue preserves
    // instruction order while the LSU is waiting for an in-order response.
    localparam QUEUE_BITS = DATA_OUTSTANDING > 1 ? $clog2(DATA_OUTSTANDING) : 1;
    localparam integer LAST_ENTRY = DATA_OUTSTANDING - 1;
    localparam [QUEUE_BITS - 1 : 0] LAST_SLOT = LAST_ENTRY[QUEUE_BITS - 1 : 0];
    reg [QUEUE_BITS - 1 : 0] q_head, q_tail;
    reg [DATA_OUTSTANDING - 1 : 0] q_pending, q_barrier;
    reg [DATA_OUTSTANDING - 1 : 0] q_memory, q_taken, q_predicted, q_integer;
    reg [31 : 0] q_pc[0 : DATA_OUTSTANDING - 1];
    reg [31 : 0] q_value[0 : DATA_OUTSTANDING - 1];
    reg [4 : 0] q_rd[0 : DATA_OUTSTANDING - 1];
    reg [3 : 0] q_class[0 : DATA_OUTSTANDING - 1];
    reg [3 : 0] q_op[0 : DATA_OUTSTANDING - 1];
    reg [2 : 0] q_csr[0 : DATA_OUTSTANDING - 1];
    wire q_busy = |q_pending;
    wire q_full = &q_pending;
    wire q_blocks_issue = |(q_pending & q_barrier);
    wire q_head_memory = q_busy && q_memory[q_head];
    wire lsu_take = live && q_head_memory;
    wire q_pop = live && q_busy && (!q_head_memory || lsu_done);

    function [QUEUE_BITS - 1 : 0] next_slot;
        input [QUEUE_BITS - 1 : 0] slot;
        begin
            next_slot = slot == LAST_SLOT ? 0 : slot + 1'b1;
        end
    endfunction

    // Barriers keep any unresolved control transfer or CSR write older than
    // a bus offer. An enabled interrupt stops new offers and drains those
    // already visible to memory.
    wire offer = m_can_issue && m_memory && !q_full && !q_blocks_issue;
    wire issue_candidate = offer && (!irq_pending || m_offer_held);
    wire issue_valid = !reset && offer && (!irq_waiting || m_offer_held);
    localparam LOAD_BYPASS = `RISC_DOOM_UARCH_LOAD_BYPASS;
    localparam LSU_OFFER = `RISC_DOOM_UARCH_LSU_OFFER;
    risc_doom_lsu #(.OUTSTANDING(DATA_OUTSTANDING),
                    .LOAD_BYPASS(LOAD_BYPASS),
                    .LSU_OFFER(LSU_OFFER))
        memory(.clk(clk),
               .reset(reset),
               .issue_valid(issue_valid),
               .issue_ready(issue_ready),
               .issue_available(issue_available),
               .issue_store(m_store),
               .issue_can_fault(dmem_req_can_fault),
               .issue_operation(m_op),
               .issue_addr(m_value),
               .issue_data(m_store_data),
               .busy(lsu_busy),
               .req_valid(dmem_req_valid),
               .req_ready(dmem_req_ready),
               .req_addr(dmem_req_addr),
               .req_write(dmem_req_write),
               .req_mask(dmem_req_mask),
               .req_data(dmem_req_data),
               .rsp_valid(dmem_rsp_valid),
               .rsp_fault(dmem_rsp_fault),
               .rsp_data(dmem_rsp_data),
               .out_valid(lsu_done),
               .out_ready(lsu_take),
               .out_data(load_result),
               .out_addr(lsu_addr),
               .out_illegal(),
               .out_misaligned(lsu_misaligned),
               .out_access_fault(lsu_access_fault));

    // Iterative arithmetic keeps the MEM slot while executing and only starts
    // once all older queued instructions have reached WB.
    wire m_extension, ext_valid, ext_ready, ext_done;
    wire [31 : 0] ext_result;
    wire m_integer_ready;
    wire d_indexed_load, x_indexed_load, x_early_result, m_early_result;
    localparam MULTIPLIER = `RISC_DOOM_UARCH_MULTIPLIER;
    localparam PIPELINED_MULTIPLY = MULTIPLIER == 2;
    localparam DIVIDER = `RISC_DOOM_UARCH_DIVIDER;
    localparam DEEP_SLOTS = ENABLE_MULTICYCLE && DIVIDER == 1 ? 19 : 0;
    localparam DEEP_PORTS = DEEP_SLOTS > 0 ? DEEP_SLOTS : 1;
    wire [31 : 0] deep_quotient;
    wire divide_result_valid;
    wire [3 : 0] x_to_m_op;
    wire [31 : 0] x_to_m_value, m_integer_value;
    wire lsu_accepted = issue_valid && issue_ready;
    wire ext_accepted = ext_valid && ext_ready;
    generate
        if (ENABLE_DSPOT != 0)
        begin : with_spot
            wire d_spot = d_class == `RD_CLASS_SPOT;
            assign regular_uses_a = base_uses_a || d_spot;
            assign regular_writes = base_writes || d_spot;
            assign x_early_result =
                       early_result(x_class) || x_class == `RD_CLASS_SPOT;
            assign m_early_result =
                       early_result(m_class) || m_class == `RD_CLASS_SPOT;
        end
        else
        begin : without_spot
            assign regular_uses_a = base_uses_a;
            assign regular_writes = base_writes;
            assign x_early_result = early_result(x_class);
            assign m_early_result = early_result(m_class);
        end

        if (ENABLE_DLBUX != 0)
        begin : with_indexed_load
            assign d_indexed_load =
                       d_class == `RD_CLASS_LOAD && d_op == `RD_OP_LBUX;
            assign x_indexed_load =
                       x_class == `RD_CLASS_LOAD && x_op == `RD_OP_LBUX;
            assign regular_uses_b = base_uses_b || d_indexed_load;
            // Resolve addressing in EX. MEM issues an ordinary LBU.
            assign x_to_m_op =
                       x_indexed_load ? `RISC_DOOM_LSU_BYTE_UNSIGNED : x_op;
        end
        else
        begin : without_indexed_load
            assign d_indexed_load = 1'b0;
            assign x_indexed_load = 1'b0;
            assign regular_uses_b = base_uses_b;
            assign x_to_m_op = x_op;
        end

        if (ENABLE_MULDIV != 0)
        begin : with_m_decode
            risc_doom_muldiv_decode muldiv_decode(.instruction(d_instruction),
                                                  .claim(extension_claim),
                                                  .operation(
                                                      extension_operation));
        end
        else
        begin : without_m_decode
            assign extension_claim = 1'b0;
            assign extension_operation = 4'b0;
        end

        if (ENABLE_MULTICYCLE)
        begin : with_muldiv
            wire d_extension = d_class == `RD_CLASS_EXT;
            assign d_uses_a = regular_uses_a || d_extension;
            assign d_uses_b = regular_uses_b || d_extension;
            assign d_writes = regular_writes || d_extension;
            wire x_extension = x_class == `RD_CLASS_EXT;
            wire m_arithmetic = m_class == `RD_CLASS_EXT;
            wire [31 : 0] array_product;
            wire [31 : 0] array_quotient;
            assign deep_quotient = array_quotient;

            assign x_to_m_value = x_extension ? x_operand_a : x_value;
            // A streamed divide arrives in m_value. A streamed product
            // finishes its carry-propagate add in MEM.
            if (PIPELINED_MULTIPLY && DIVIDER == 1)
            begin : streamed_arithmetic
                assign m_extension = 1'b0;
                assign ext_valid = 1'b0;
                assign m_integer_ready = m_early_result || m_arithmetic;
                assign m_integer_value =
                           m_arithmetic && !m_op[2] ? array_product : m_value;
            end
            else
            begin : with_iterative_requests
                wire [31 : 0] bypass_value;
                if (PIPELINED_MULTIPLY || DIVIDER == 1)
                begin : mixed_arithmetic
                    // Only the non-pipelined opcode class issues a MEM request.
                    wire streamed = m_arithmetic && (m_op[2] == (DIVIDER == 1));
                    assign m_extension = m_arithmetic && !streamed;
                    assign m_integer_ready = m_early_result || streamed ||
                                             (m_extension && ext_done);
                    if (PIPELINED_MULTIPLY)
                        assign bypass_value =
                                   streamed ? array_product : m_value;
                    else
                        assign bypass_value = m_value;
                end
                else
                begin : iterative_arithmetic
                    assign m_extension = m_arithmetic;
                    assign m_integer_ready =
                               m_early_result || (m_extension && ext_done);
                    assign bypass_value = m_value;
                end
                assign m_integer_value =
                           m_extension ? ext_result : bypass_value;
                assign ext_valid =
                           !reset && m_can_issue && m_extension && !q_busy;
            end
            risc_doom_muldiv #(.ENABLE_DFIX(ENABLE_DFIX),
                               .MULTIPLIER(MULTIPLIER),
                               .DIVIDER(DIVIDER))
                muldiv(.clk(clk),
                       .reset(reset),
                       .req_valid(ext_valid),
                       .req_ready(ext_ready),
                       .op(m_op),
                       .lhs(m_value),
                       .rhs(m_store_data),
                       .done(ext_done),
                       .result(ext_result),
                       // Reset kills m_valid. The next multiply replaces
                       // both product rows and the operation on entry to MEM.
                       .multiply_advance(active && x_valid && x_ready &&
                                         x_extension && !x_op[2]),
                       .multiply_op(x_op),
                       .multiply_lhs(x_operand_a),
                       .multiply_rhs(x_operand_b),
                       .multiply_result(array_product),
                       .divide_result(array_quotient),
                       .divide_pipe_advance(deep_step),
                       .divide_pipe_valid(deep_launch),
                       .divide_pipe_reset(!live),
                       .divide_result_valid(divide_result_valid));
        end
        else
        begin : without_muldiv
            assign d_uses_a = regular_uses_a;
            assign d_uses_b = regular_uses_b;
            assign d_writes = regular_writes;
            assign x_to_m_value = x_value;
            assign m_integer_ready = m_early_result;
            assign m_integer_value = m_value;
            assign m_extension = 1'b0;
            assign ext_valid = 1'b0;
            assign ext_ready = 1'b0;
            assign ext_done = 1'b0;
            assign ext_result = 32'b0;
            assign deep_quotient = 32'b0;
            assign divide_result_valid = 1'b0;
        end
    endgenerate

    wire m_done = m_valid && (m_memory ? lsu_accepted
                                       : !q_full && (!m_extension || ext_done));
    wire q_push = live && m_done && (m_memory || q_busy);
    wire direct_w = live && m_done && !m_memory && !q_busy;
    // Capacity can propagate to EX independently of reset. Only a live
    // instruction can use the slot or acknowledge the memory operation.
    wire m_ready = !m_valid ||
                   (m_memory ? issue_candidate && issue_available : m_done);
    // The ALU and upper-immediate classes produce their final value in EX.
    // A dependent load operand can bypass the head completion. The latch
    // into EX isolates that path from every new bus offer.
    function early_result;
        input [3 : 0] unit_class;
        begin
            early_result = unit_class == `RD_CLASS_ALU ||
                           unit_class == `RD_CLASS_ALUI ||
                           unit_class == `RD_CLASS_UPPER;
        end
    endfunction
    wire q_load_ready =
             q_head_memory && lsu_done && !lsu_misaligned && !lsu_access_fault;

    // Decode can enter EX when its preceding load is accepted by memory.
    // Remember the producer slot until the data can bypass into EX or be
    // latched in a stalled EX packet.
    reg x_defer_a, x_defer_b;
    reg [QUEUE_BITS - 1 : 0] x_load_slot;
    wire x_load_ready = q_load_ready && q_head == x_load_slot;
    wire x_operands_ready = !(x_defer_a || x_defer_b) || x_load_ready;
    wire [DEEP_PORTS - 1 : 0] deep_valid;
    wire [31 : 0] deep_pc[0 : DEEP_PORTS - 1];
    wire [4 : 0] deep_rd[0 : DEEP_PORTS - 1];
    wire deep_active, deep_step, deep_launch, deep_pending_a, deep_pending_b;
    wire x_deep_divide, x_can_advance;
    wire x_ready = !x_valid || (x_operands_ready && x_can_advance);

    localparam PACKET_BITS = 82;
    wire [PACKET_BITS - 1 : 0] x_packet = {x_pc,        x_rd,
                                           x_class,     x_to_m_op,
                                           x_taken,     x_predict,
                                           x_operand_b, x_immediate[2 : 0]};
    wire [PACKET_BITS - 1 : 0] m_input_packet;
    wire [31 : 0] m_input_value;
    wire m_input_valid;
    generate
        if (DEEP_SLOTS > 0)
        begin : divide_conveyor
            localparam LAST = DEEP_SLOTS - 1;
            wire [3 : 0] operation[0 : LAST];
            wire [DEEP_SLOTS - 1 : 0] writers_a, writers_b;
            genvar stage;
            assign x_deep_divide = x_class == `RD_CLASS_EXT && x_op[2];
            assign deep_active = |deep_valid;
            assign deep_step = live && m_ready;
            assign deep_launch = deep_step && x_valid && x_operands_ready &&
                                 x_deep_divide;
            assign x_can_advance = m_ready && (!deep_active || x_deep_divide);

            // Consecutive divides can issue together. A different
            // instruction waits for the burst to drain, then takes the
            // ordinary EX-to-MEM path without an extra pipeline stage.
            for (stage = 0; stage < DEEP_SLOTS; stage = stage + 1)
            begin : token
                reg valid;
                reg [31 : 0] pc;
                reg [4 : 0] rd;
                reg [3 : 0] op;
                wire input_valid;
                wire [31 : 0] input_pc;
                wire [4 : 0] input_rd;
                wire [3 : 0] input_op;
                if (stage == 0)
                begin : issue
                    assign input_valid = deep_launch;
                    assign input_pc = x_pc;
                    assign input_rd = x_rd;
                    assign input_op = x_op;
                end
                else
                begin : forward_token
                    assign input_valid = deep_valid[stage - 1];
                    assign input_pc = deep_pc[stage - 1];
                    assign input_rd = deep_rd[stage - 1];
                    assign input_op = operation[stage - 1];
                end
                always @(posedge clk)
                begin
                    if (!live)
                        valid <= 1'b0;
                    else if (deep_step)
                    begin
                        valid <= input_valid;
                        if (input_valid)
                        begin
                            pc <= input_pc;
                            rd <= input_rd;
                            op <= input_op;
                        end
                    end
                end
                assign deep_valid[stage] = valid;
                assign deep_pc[stage] = pc;
                assign deep_rd[stage] = rd;
                assign operation[stage] = op;
                wire writes_register = valid && rd != 0;
                assign writers_a[stage] = writes_register && source_a == rd;
                assign writers_b[stage] = writes_register && source_b == rd;
            end
            assign deep_pending_a = |writers_a;
            assign deep_pending_b = |writers_b;
            assign m_input_valid =
                       deep_active
                           ? deep_valid[LAST] && divide_result_valid
                           : x_valid && x_operands_ready && !x_deep_divide;
            assign m_input_packet =
                       deep_active ? {deep_pc[LAST], deep_rd[LAST],
                                      `RD_CLASS_EXT, operation[LAST], 37'b0}
                                   : x_packet;
            assign m_input_value = deep_active ? deep_quotient : x_to_m_value;
        end
        else
        begin : direct_execute
            assign x_can_advance = m_ready;
            assign m_input_valid = x_valid && x_operands_ready;
            assign m_input_packet = x_packet;
            assign m_input_value = x_to_m_value;
            assign deep_valid = 0;
            assign deep_pc[0] = 0;
            assign deep_rd[0] = 0;
            assign deep_active = 1'b0;
            assign deep_step = 1'b0;
            assign deep_launch = 1'b0;
            assign deep_pending_a = 1'b0;
            assign deep_pending_b = 1'b0;
            assign x_deep_divide = 1'b0;
        end
    endgenerate
    assign x_operand_a = x_defer_a ? load_result : x_lhs;
    assign x_operand_b = x_defer_b ? load_result : x_rhs;
    // A deferred operand can use the LSU reply directly in EX. Interlocking
    // instead holds only a dependent instruction in decode until the result
    // can be forwarded there, keeping the response off the EX result path.
    localparam LOAD_USE = `RISC_DOOM_UARCH_LOAD_USE;
    wire m_defer_load;
    generate
        if (LOAD_USE != 0)
        begin : deferred_load_use
            assign m_defer_load = m_class == `RD_CLASS_LOAD && dmem_req_valid &&
                                  dmem_req_ready;
        end
        else
        begin : interlocked_load_use
            assign m_defer_load = 1'b0;
        end
    endgenerate
    localparam FORWARDING = `RISC_DOOM_UARCH_FORWARDING;
    wire [33 : 0] lhs, rhs;
    generate
        if (FORWARDING != 0)
        begin : with_forwarding
            // Bit 33 defers an EX operand. Bit 32 interlocks when the youngest
            // producer can neither supply the value nor reserve a deferred
            // operand.
            function [33 : 0] operand;
                input [4 : 0] source;
                input [31 : 0] stored;
                input pending_divide;
                integer age;
                reg [QUEUE_BITS - 1 : 0] slot;
                begin
                    operand = {2'b0, stored};
                    if (wb_write && wb_rd == source)
                        operand = {2'b0, wb_data};
                    slot = q_head;
                    for (age = 0; age < DATA_OUTSTANDING; age = age + 1)
                    begin
                        if (q_pending[slot] && q_rd[slot] == source)
                        begin
                            if (q_memory[slot])
                                operand = {1'b0,
                                           !(slot == q_head && q_load_ready),
                                           load_result};
                            else
                                operand = {1'b0, !q_integer[slot],
                                           q_value[slot]};
                        end
                        slot = next_slot(slot);
                    end
                    if (m_valid && m_rd == source)
                        operand = {m_defer_load,
                                   !(m_integer_ready || m_defer_load),
                                   m_integer_value};
                    if (DEEP_SLOTS != 0 && pending_divide)
                        operand = {1'b0, 1'b1, 32'b0};
                    if (x_valid && x_rd == source)
                        operand = {1'b0, !(x_early_result && x_operands_ready),
                                   x_value};
                end
            endfunction
            // Match register fields in parallel with opcode decode. An unused
            // source or r0 takes the register file value without a dependency.
            assign lhs = source_a != 0 ? operand(d_rs1, d_lhs, deep_pending_a)
                                       : {2'b0, d_lhs};
            assign rhs = source_b != 0 ? operand(d_rs2, d_rhs, deep_pending_b)
                                       : {2'b0, d_rhs};
        end
        else
        begin : without_forwarding
            wire [DATA_OUTSTANDING - 1 : 0] queued_a, queued_b;
            genvar slot;
            for (slot = 0; slot < DATA_OUTSTANDING; slot = slot + 1)
            begin : interlocked_slot
                assign queued_a[slot] =
                           q_pending[slot] && q_rd[slot] == source_a;
                assign queued_b[slot] =
                           q_pending[slot] && q_rd[slot] == source_b;
            end

            function [33 : 0] interlocked_operand;
                input [4 : 0] source;
                input [31 : 0] stored;
                input queued;
                reg blocked;
                begin
                    // Include a writer on the current WB edge. Decode can
                    // sample the updated register file on the following cycle.
                    blocked = queued || (wb_write && wb_rd == source) ||
                              (m_valid && m_rd == source) ||
                              (x_valid && x_rd == source);
                    interlocked_operand = {1'b0, source != 0 && blocked,
                                           stored};
                end
            endfunction
            assign lhs = interlocked_operand(source_a, d_lhs,
                                             (|queued_a) || deep_pending_a);
            assign rhs = interlocked_operand(source_b, d_rhs,
                                             (|queued_b) || deep_pending_b);
        end
    endgenerate
    wire hazard = lhs[32] || rhs[32];
    assign d_ready = live && x_ready && !hazard;

    reg [31 : 0] w_pc, w_value;
    reg [3 : 0] w_class, w_op;
    reg [2 : 0] w_csr;
    reg w_taken, w_misaligned, w_access_fault;
    assign wb_rd = w_rd;
    assign retire_pc = w_pc;
    wire [31 : 0] sequential_pc;
    generate
        if (BTB_ENTRIES != 0)
        begin : with_btb
            // A not-taken repair feeds the next prediction's PC + 4 adder.
            // Carry the fall-through into WB to avoid two serial adders.
            // A queued head owns the next valid WB slot even while stalled.
            reg [31 : 0] fallthrough;
            always @(posedge clk)
                fallthrough <= (q_busy ? q_pc[q_head] : m_pc) + 32'd4;
            assign sequential_pc = fallthrough;
            wire direct = w_class == `RD_CLASS_BRANCH ||
                          (w_class == `RD_CLASS_JUMP && w_op == `RD_OP_JAL);
            risc_doom_btb #(.ENTRIES(BTB_ENTRIES))
                predictor(.clk(clk),
                          .reset(reset),
                          .advance(lookup_advance),
                          .redirect(fetch_redirect || prediction_redirect),
                          .pc(lookup_pc),
                          .hit(lookup_hit),
                          .predict_taken(lookup_taken),
                          .target(lookup_target),
                          .train(retire_valid && direct),
                          .taken(w_taken),
                          .train_pc(w_pc[31 : 2]),
                          .train_target(w_value[31 : 2]));
        end
        else
        begin : without_btb
            assign sequential_pc = w_pc + 32'd4;
            assign lookup_hit = 0;
            assign lookup_taken = 0;
            assign lookup_target = 0;
        end
    endgenerate
    risc_doom_commit #(.RESET_TRAP_VECTOR(RESET_TRAP_VECTOR))
        commit(.clk(clk),
               .reset(reset),
               .irq_external(irq_external),
               .irq_defer(m_issued || m_offer_held || lsu_busy),
               .irq_waiting(irq_waiting),
               .irq_pending(irq_pending),
               .flush_pending(flush_pending),
               .fetch_redirect(fetch_redirect),
               .fetch_target(fetch_target),
               .valid(w_valid),
               .unit_class(w_class),
               .operation(w_op),
               .csr(w_csr),
               .rd(w_rd),
               .pc(w_pc),
               .value(w_value),
               .taken(w_taken),
               .predicted(w_predicted),
               .data_misaligned(w_misaligned),
               .data_access_fault(w_access_fault),
               .retire_valid(retire_valid),
               .wb_write(wb_write),
               .wb_data(wb_data),
               .flush(flush),
               .redirect_valid(redirect_valid),
               .redirect_pc(redirect_pc),
               .sequential_pc(sequential_pc),
               .halted(halted));

    // Clear validity on reset/flush. A stalled stage retains its whole packet.
    always @(posedge clk)
    begin
        if (!live)
        begin
            x_valid <= 0;
            x_prediction_sent <= 0;
            m_valid <= 0;
            w_valid <= 0;
            m_issued <= 0;
            m_offer_held <= 0;
            x_defer_a <= 0;
            x_defer_b <= 0;
            q_head <= 0;
            q_tail <= 0;
            q_pending <= 0;
            if (reset)
                w_pc <= RESET_PC;
            else if (redirect_valid)
                w_pc <= redirect_pc;
        end
        else
        begin
            m_offer_held <= dmem_req_valid && !dmem_req_ready;
            x_prediction_sent <=
                !x_ready && (x_prediction_sent || prediction_redirect);
            if (x_ready)
            begin
                // A hazard inserts a bubble. Only validity needs the interlock
                // decision; decode retries the same instruction on the next
                // edge.
                x_valid <= d_valid && !hazard;
                if (d_valid)
                begin
                    x_pc <= d_pc;
                    x_rd <= d_writes ? d_rd : 5'd0;
                    x_class <= d_class;
                    x_predict <= d_predict;
                    x_op <= d_op;
                    x_lhs <= d_needs_word ? d_instruction : lhs[31 : 0];
                    x_rhs <= rhs[31 : 0];
                    // Branches and early JAL carry absolute targets.
                    x_immediate <= d_absolute ? d_target : d_immediate;
                    x_defer_a <= lhs[33];
                    x_defer_b <= rhs[33];
                    x_load_slot <= q_tail;
                end
            end
            else if (x_load_ready)
            begin
                x_lhs <= x_operand_a;
                x_rhs <= x_operand_b;
                x_defer_a <= 0;
                x_defer_b <= 0;
            end
            if (m_ready)
            begin
                m_valid <= m_input_valid;
                m_issued <= 0;
                if (m_input_valid)
                begin
                    {m_pc,    m_rd,        m_class,      m_op,
                     m_taken, m_predicted, m_store_data, m_csr} <=
                        m_input_packet;
                    m_value <= m_input_value;
                end
            end
            else if (ext_accepted)
                m_issued <= 1;

            if (q_pop)
            begin
                q_pending[q_head] <= 0;
                q_head <= next_slot(q_head);
            end
            if (q_push)
            begin
                q_pending[q_tail] <= 1;
                q_tail <= next_slot(q_tail);
                q_pc[q_tail] <= m_pc;
                q_rd[q_tail] <= m_rd;
                q_class[q_tail] <= m_class;
                q_op[q_tail] <= m_op;
                q_csr[q_tail] <= m_csr;
                q_taken[q_tail] <= m_taken;
                q_predicted[q_tail] <= m_predicted;
                q_value[q_tail] <= m_integer_value;
                q_integer[q_tail] <= m_integer_ready;
                q_memory[q_tail] <= m_memory;
                q_barrier[q_tail] <=
                    (m_taken || m_predicted) || m_class == `RD_CLASS_ILLEGAL ||
                    (m_class == `RD_CLASS_SYSTEM && m_op != `RD_OP_CSRR);
            end

            w_valid <= q_pop || direct_w;
            if (q_pop)
            begin
                w_pc <= q_pc[q_head];
                w_rd <= q_rd[q_head];
                w_class <= q_class[q_head];
                w_op <= q_op[q_head];
                w_csr <= q_csr[q_head];
                w_taken <= q_taken[q_head];
                w_predicted <= q_predicted[q_head];
                w_misaligned <= q_head_memory && lsu_misaligned;
                w_access_fault <= q_head_memory && lsu_access_fault;
                w_value <= q_head_memory ? q_memory_value : q_value[q_head];
            end
            else if (direct_w)
            begin
                w_pc <= m_pc;
                w_rd <= m_rd;
                w_class <= m_class;
                w_op <= m_op;
                w_csr <= m_csr;
                w_taken <= m_taken;
                w_predicted <= m_predicted;
                w_misaligned <= 0;
                w_access_fault <= 0;
                w_value <= m_integer_value;
            end
            // An empty WB retains the next architectural PC so interrupt
            // entry is independent of speculative or stalled instruction fetch.
            else if (retire_valid)
                w_pc <= w_taken ? w_value : sequential_pc;
        end
    end
`ifdef RISC_DOOM_CORE_FORMAL
`include "controller_properties.svh"
`endif
endmodule
