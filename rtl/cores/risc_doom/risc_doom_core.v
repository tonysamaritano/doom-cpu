`include "risc_doom_decode.vh"

module risc_doom_core
    #(parameter [31 : 0] RESET_PC = 0, RESET_TRAP_VECTOR = 32'h100)
    (input wire clk, reset,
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
    wire flush, redirect_valid;
    wire [31 : 0] redirect_pc;

    // The fetch unit's held packet is the IF/ID register.
    wire d_valid, d_ready;
    wire [31 : 0] d_pc, d_instruction, d_immediate;
    risc_doom_fetch #(.RESET_PC(RESET_PC))
        fetch(.clk(clk),
              .reset(reset),
              .redirect_valid(redirect_valid),
              .redirect_pc(redirect_pc),
              .req_valid(imem_req_valid),
              .req_ready(imem_req_ready),
              .req_addr(imem_req_addr),
              .rsp_valid(imem_rsp_valid),
              .rsp_data(imem_rsp_data),
              .out_valid(d_valid),
              .out_ready(d_ready),
              .out_pc(d_pc),
              .out_instruction(d_instruction));
    wire [3 : 0] d_class, d_op;
    wire [4 : 0] d_rd, d_rs1, d_rs2;
    risc_doom_decode decode(.instruction(d_instruction),
                            .extension_claim(1'b0),
                            .extension_operation(4'b0),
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
    wire d_uses_a = d_class == `RD_CLASS_ALU || d_class == `RD_CLASS_ALUI ||
                    d_class == `RD_CLASS_BRANCH || d_class == `RD_CLASS_LOAD ||
                    d_class == `RD_CLASS_STORE ||
                    (d_class == `RD_CLASS_JUMP && d_op == `RD_OP_JALR) ||
                    d_csr_write;
    wire d_uses_b = d_class == `RD_CLASS_ALU || d_class == `RD_CLASS_BRANCH ||
                    d_class == `RD_CLASS_STORE;
    wire d_writes = d_class == `RD_CLASS_ALU || d_class == `RD_CLASS_ALUI ||
                    d_class == `RD_CLASS_UPPER || d_class == `RD_CLASS_JUMP ||
                    d_class == `RD_CLASS_LOAD ||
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
    risc_doom_core_ex execute(.unit_class(x_class),
                              .operation(x_op),
                              .pc(x_pc),
                              .lhs(x_lhs),
                              .rhs(x_rhs),
                              .immediate(x_immediate),
                              .value(x_value),
                              .taken(x_taken));

    reg [31 : 0] m_pc, m_value, m_store_data;
    reg [3 : 0] m_class, m_op;
    reg [1 : 0] m_csr;
    reg m_taken, m_issued;
    wire m_store = m_class == `RD_CLASS_STORE;
    wire m_memory = m_store || m_class == `RD_CLASS_LOAD;
    wire live = !reset && !halted && !flush;
    wire issue_ready, lsu_done, lsu_misaligned;
    wire [31 : 0] load_result;
    wire issue_valid = live && m_valid && m_memory && !m_issued;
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

    wire m_done = m_valid && (!m_memory || lsu_done);
    wire m_ready = !m_valid || m_done;
    wire x_ready = !x_valid || m_ready;
    // The ALU and upper-immediate classes produce their final value in EX.
    // A load produces its extended value in MEM. Links and CSR reads use WB.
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
    wire [31 : 0] m_operand = m_class == `RD_CLASS_LOAD ? load_result : m_value;

    // Bit 32 interlocks the consumer if its youngest producer is still busy.
    function [32 : 0] operand;
        input [4 : 0] source;
        input [31 : 0] stored;
        begin
            if (source != 0 && x_valid && x_rd == source)
                operand = {!early_result(x_class), x_value};
            else if (source != 0 && m_valid && m_rd == source)
                operand = {!(early_result(m_class) || m_load_ready), m_operand};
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
    reg [1 : 0] w_csr;
    reg w_taken, w_misaligned;
    assign wb_rd = w_rd;
    assign retire_pc = w_pc;
    risc_doom_commit #(.RESET_TRAP_VECTOR(RESET_TRAP_VECTOR))
        commit(.clk(clk),
               .reset(reset),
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
                    m_op <= x_op;
                    m_value <= x_value;
                    m_taken <= x_taken;
                    m_store_data <= x_rhs;
                    m_csr <= x_immediate[1 : 0];
                end
            end
            else if (issue_valid && issue_ready)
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
                w_value <=
                    (m_memory && !lsu_misaligned) ? load_result : m_value;
            end
        end
    end
`ifdef RISC_DOOM_CORE_FORMAL
`include "controller_properties.svh"
`endif
endmodule
