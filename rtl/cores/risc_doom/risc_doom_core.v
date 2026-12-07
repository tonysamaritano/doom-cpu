`include "risc_doom_decode.vh"
`include "risc_doom_lsu_ops.vh"

module risc_doom_core
    #(parameter [31 : 0] RESET_PC = 0, RESET_TRAP_VECTOR = 32'h100,
                         ICACHE_INDEX_BITS = 0)
    (input wire clk, reset, irq_external,
     output wire imem_req_valid,
     input wire imem_req_ready,
     output wire [31 : 0] imem_req_addr,
     input wire imem_rsp_valid,
     input wire [31 : 0] imem_rsp_data,

     output wire dmem_req_valid, dmem_req_write,
     input wire dmem_req_ready,
     output wire [31 : 0] dmem_req_addr, dmem_req_data,
     output wire [3 : 0] dmem_req_mask,
     input wire dmem_rsp_valid,
     input wire [31 : 0] dmem_rsp_data,

     output wire retire_valid, wb_write, halted,
     output wire [31 : 0] retire_pc, wb_data,
     output wire [4 : 0] wb_rd);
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

    wire flush, redirect_valid;
    wire [31 : 0] redirect_pc;

    // The fetch unit's held packet is the IF/ID register.
    wire d_valid, d_ready;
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
    risc_doom_fetch #(.RESET_PC(RESET_PC))
        fetch(.clk(clk),
              .reset(reset),
              .redirect_valid(redirect_valid),
              .redirect_pc(redirect_pc),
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
    wire [31 : 0] x_value;
    wire x_taken;
    risc_doom_core_ex #(.ENABLE_DSPOT(ENABLE_DSPOT),
                        .ENABLE_DLBUX(ENABLE_DLBUX))
        execute(.unit_class(x_class),
                .operation(x_op),
                .pc(x_pc),
                .lhs(x_lhs),
                .rhs(x_rhs),
                .immediate(x_immediate),
                .value(x_value),
                .taken(x_taken));

    reg [31 : 0] m_pc, m_value, m_store_data;
    reg [3 : 0] m_class, m_op;
    reg [2 : 0] m_csr;
    reg m_taken, m_issued;
    wire m_store = m_class == `RD_CLASS_STORE;
    wire m_memory = m_store || m_class == `RD_CLASS_LOAD;
    wire live = !reset && !halted && !flush;
    wire issue_ready, lsu_done, lsu_misaligned;
    wire [31 : 0] load_result;
    wire m_can_issue = live && m_valid && !m_issued;
    wire issue_valid = m_can_issue && m_memory;
    risc_doom_lsu memory(.clk(clk),
                         .reset(reset),
                         .issue_valid(issue_valid),
                         .issue_ready(issue_ready),
                         .issue_store(m_store),
                         .issue_operation(m_op),
                         .issue_addr(m_value),
                         .issue_data(m_store_data),
                         .req_valid(dmem_req_valid),
                         .req_ready(dmem_req_ready),
                         .req_addr(dmem_req_addr),
                         .req_write(dmem_req_write),
                         .req_mask(dmem_req_mask),
                         .req_data(dmem_req_data),
                         .rsp_valid(dmem_rsp_valid),
                         .rsp_data(dmem_rsp_data),
                         .out_valid(lsu_done),
                         .out_ready(live),
                         .out_data(load_result),
                         .out_addr(),
                         .out_illegal(),
                         .out_misaligned(lsu_misaligned));

    // The LSU and arithmetic unit issue from MEM, where any older redirect or
    // trap suppresses the request. The held MEM packet supplies pending
    // operands.
    wire m_extension, ext_valid, ext_ready, ext_done;
    wire [31 : 0] ext_result;
    wire m_done, m_accepted, m_integer_ready;
    wire d_indexed_load, x_indexed_load, x_early_result, m_early_result;
    wire [3 : 0] x_to_m_op;
    wire [31 : 0] x_to_m_value, m_integer_value;
    wire lsu_accepted = issue_valid && issue_ready;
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
            assign x_to_m_value = x_class == `RD_CLASS_EXT ? x_lhs : x_value;
            assign m_extension = m_class == `RD_CLASS_EXT;
            assign ext_valid = m_can_issue && m_extension;
            wire ext_accepted = ext_valid && ext_ready;
            assign m_accepted = lsu_accepted || ext_accepted;
            assign m_done = m_valid &&
                            (m_memory ? lsu_done : !m_extension || ext_done);
            assign m_integer_ready =
                       m_early_result || (m_extension && ext_done);
            assign m_integer_value = m_extension ? ext_result : m_value;
            risc_doom_muldiv #(.ENABLE_DFIX(ENABLE_DFIX))
                muldiv(.clk(clk),
                       .reset(reset),
                       .req_valid(ext_valid),
                       .req_ready(ext_ready),
                       .op(m_op),
                       .lhs(m_value),
                       .rhs(m_store_data),
                       .done(ext_done),
                       .result(ext_result));
        end
        else
        begin : without_muldiv
            assign d_uses_a = regular_uses_a;
            assign d_uses_b = regular_uses_b;
            assign d_writes = regular_writes;
            assign x_to_m_value = x_value;
            assign m_accepted = lsu_accepted;
            assign m_done = m_valid && (!m_memory || lsu_done);
            assign m_integer_ready = m_early_result;
            assign m_integer_value = m_value;
            assign m_extension = 1'b0;
            assign ext_valid = 1'b0;
            assign ext_ready = 1'b0;
            assign ext_done = 1'b0;
            assign ext_result = 32'b0;
        end
    endgenerate

    wire m_ready = !m_valid || m_done;
    wire x_ready = !x_valid || m_ready;
    // The ALU and upper-immediate classes produce their final value in EX.
    // Loads and extension operations produce their final values in MEM.
    // Links and CSR reads use WB.
    function early_result;
        input [3 : 0] unit_class;
        begin
            early_result = unit_class == `RD_CLASS_ALU ||
                           unit_class == `RD_CLASS_ALUI ||
                           unit_class == `RD_CLASS_UPPER;
        end
    endfunction
    wire m_load_ready =
             m_class == `RD_CLASS_LOAD && lsu_done && !lsu_misaligned;
    wire m_result_ready = m_integer_ready || m_load_ready;
    wire [31 : 0] m_operand =
                      m_class == `RD_CLASS_LOAD ? load_result : m_integer_value;

    // Bit 32 interlocks the consumer if its youngest producer is still busy.
    function [32 : 0] operand;
        input [4 : 0] source;
        input [31 : 0] stored;
        begin
            if (source != 0 && x_valid && x_rd == source)
                operand = {!x_early_result, x_value};
            else if (source != 0 && m_valid && m_rd == source)
                operand = {!m_result_ready, m_operand};
            else if (wb_write && wb_rd == source)
                operand = {1'b0, wb_data};
            else
                operand = {1'b0, stored};
        end
    endfunction
    wire [32 : 0] lhs = operand(source_a, d_lhs);
    wire [32 : 0] rhs = operand(source_b, d_rhs);
    wire hazard = lhs[32] || rhs[32];
    assign d_ready = live && x_ready && !hazard;

    reg [31 : 0] w_pc, w_value;
    reg [3 : 0] w_class, w_op;
    reg [2 : 0] w_csr;
    reg w_taken, w_misaligned;
    assign wb_rd = w_rd;
    assign retire_pc = w_pc;
    wire [31 : 0] sequential_pc;
    risc_doom_commit #(.RESET_TRAP_VECTOR(RESET_TRAP_VECTOR))
        commit(.clk(clk),
               .reset(reset),
               .irq_external(irq_external),
               .irq_defer(m_issued),
               .valid(w_valid),
               .unit_class(w_class),
               .operation(w_op),
               .csr(w_csr),
               .rd(w_rd),
               .pc(w_pc),
               .value(w_value),
               .taken(w_taken),
               .data_misaligned(w_misaligned),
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
            m_valid <= 0;
            w_valid <= 0;
            m_issued <= 0;
            if (reset)
                w_pc <= RESET_PC;
            else if (redirect_valid)
                w_pc <= redirect_pc;
        end
        else
        begin
            if (x_ready)
            begin
                x_valid <= d_valid && !hazard;
                if (d_valid && !hazard)
                begin
                    x_pc <= d_pc;
                    x_rd <= d_writes ? d_rd : 5'd0;
                    x_class <= d_class;
                    x_op <= d_op;
                    x_lhs <= d_needs_word ? d_instruction : lhs[31 : 0];
                    x_rhs <= rhs[31 : 0];
                    x_immediate <= d_immediate;
                end
            end
            if (m_ready)
            begin
                m_valid <= x_valid;
                m_issued <= 0;
                if (x_valid)
                begin
                    m_pc <= x_pc;
                    m_rd <= x_rd;
                    m_class <= x_class;
                    m_op <= x_to_m_op;
                    m_value <= x_to_m_value;
                    m_taken <= x_taken;
                    m_store_data <= x_rhs;
                    m_csr <= x_immediate[2 : 0];
                end
            end
            else if (m_accepted)
                m_issued <= 1;

            w_valid <= m_done;
            if (m_done)
            begin
                w_pc <= m_pc;
                w_rd <= m_rd;
                w_class <= m_class;
                w_op <= m_op;
                w_csr <= m_csr;
                w_taken <= m_taken;
                w_misaligned <= m_memory && lsu_misaligned;
                w_value <= (m_memory && !lsu_misaligned) ? load_result
                                                         : m_integer_value;
            end
            // An empty WB retains the next architectural PC so interrupt
            // entry is independent of speculative or stalled instruction fetch.
            else if (retire_valid)
                w_pc <= sequential_pc;
        end
    end
`ifdef RISC_DOOM_CORE_FORMAL
`include "controller_properties.svh"
`endif
endmodule
