`include "risc_doom_decode.vh"

// WB is the sole owner of traps, CSRs, register writeback and redirects.
// Payload inputs are meaningful only when valid. Flush also covers double
// fault.
module risc_doom_commit
    #(parameter [31 : 0] RESET_TRAP_VECTOR = 32'h100)
    (input wire clk, reset, valid, taken, predicted, data_misaligned,
                data_access_fault,
     input wire irq_external, irq_defer,
     input wire [3 : 0] unit_class, operation,
     input wire [2 : 0] csr,
     input wire [4 : 0] rd,
     input wire [31 : 0] pc, value,
     output wire retire_valid, wb_write,
     output reg [31 : 0] wb_data,
     output wire flush, redirect_valid, irq_waiting, fetch_redirect,
     output wire flush_pending, irq_pending,
     output wire [31 : 0] redirect_pc, sequential_pc, fetch_target,
     output reg halted);
    reg trap_active, interrupt_enable;
    reg [31 : 0] trap_vector, trap_pc, trap_cause, trap_value;
    wire system_op = unit_class == `RD_CLASS_SYSTEM;
    wire returning = system_op && operation == `RD_OP_TRET;
    wire invalid_opcode = unit_class == `RD_CLASS_ILLEGAL;
    wire illegal = invalid_opcode || (returning && !trap_active);
    wire [31 : 0] target = returning ? trap_pc : value;
    wire transfer = taken || returning;
    // Decode validates the BTB instruction class and target before
    // forwarding this bit to writeback.
    wire prediction;
    generate
        if (`RISC_DOOM_UARCH_BRANCH_TARGET_BUFFER != 0)
            assign prediction = predicted;
        else
            assign prediction = unit_class == `RD_CLASS_BRANCH && predicted;
    endgenerate
    wire repair = returning || (taken != prediction);
    wire [31 : 0] repair_pc = prediction && !taken ? sequential_pc : target;
    wire bad_target = transfer && target[1 : 0] != 0;
    wire data_fault = data_misaligned || data_access_fault;
    wire fault = illegal || data_fault || bad_target;
    wire present = valid && !halted;
    wire live = !reset && present;
    assign retire_valid = live && !fault;
    assign wb_write = retire_valid && rd != 0;

    wire csr_candidate =
             present && !fault && system_op && operation == `RD_OP_CSRW;
    wire csr_write = !reset && csr_candidate;
    wire vector_write = csr_write && csr == 3'd0;
    wire irq_enable_write = csr_write && csr == 3'd4;
    wire irq_enabled =
             csr_candidate && csr == 3'd4 ? value[0] : interrupt_enable;
    wire [31 : 0] handler_pc =
                      vector_write ? {value[31 : 2], 2'b00} : trap_vector;
    // Retire WB before taking an interrupt. An issued LSU or execution-unit
    // request reaches WB before the interrupt may flush any younger work.
    // Capacity checks can use the pending decisions without waiting for
    // reset. Only the qualified signals below can change architectural state.
    assign irq_pending = !halted && !trap_active && irq_external && irq_enabled;
    assign irq_waiting = !reset && irq_pending;
    wire irq_boundary = irq_waiting && !irq_defer;
    wire irq_take = irq_boundary && !(live && fault);
    assign sequential_pc = pc + 32'd4;
    wire [31 : 0] resume_pc =
                      retire_valid ? (transfer ? target : sequential_pc) : pc;
    // Every TRET flushes, even when it faults. A fault and an eligible
    // interrupt both flush. Keep handler priority and the trap PC mux off
    // the path that cancels younger requests on this edge.
    wire cancel = repair || invalid_opcode || data_fault ||
                  (taken && value[1 : 0] != 0);
    assign flush_pending = (present && cancel) || (irq_pending && !irq_defer);
    assign flush = !reset && flush_pending;
    assign redirect_valid = flush && !(live && fault && trap_active);
    assign redirect_pc = (live && fault) || irq_take ? handler_pc : repair_pc;

    // Instruction reads are speculative. When a taken transfer coincides
    // with IRQ entry, the registered handler redirect supersedes that offer.
    // The architectural flush and resume PC still take effect on the WB edge.
    reg deferred_redirect;
    wire direct_transfer =
             live && (taken != prediction) && (!taken || value[1 : 0] == 0);
    assign fetch_redirect = deferred_redirect || direct_transfer;
    assign fetch_target = deferred_redirect
                              ? pc
                              : (prediction && !taken ? sequential_pc : value);
    // The core saves redirect_pc in its WB PC register on every redirect.
    always @(posedge clk)
        deferred_redirect <=
            !reset && redirect_valid && (irq_take || fault || returning);

    always @*
    begin
        wb_data = value;
        if (unit_class == `RD_CLASS_JUMP)
            wb_data = sequential_pc;
        else if (system_op)
        begin
            case (csr)
                3'd0:
                    wb_data = trap_vector;
                3'd1:
                    wb_data = trap_pc;
                3'd2:
                    wb_data = trap_cause;
                3'd3:
                    wb_data = trap_value;
                default:
                    wb_data = {31'b0, csr == 3'd4 && interrupt_enable};
            endcase
        end
    end

    always @(posedge clk)
    begin
        if (reset)
        begin
            halted <= 0;
            trap_active <= 0;
            interrupt_enable <= 0;
            trap_vector <= RESET_TRAP_VECTOR;
            trap_pc <= 0;
            trap_cause <= 0;
            trap_value <= 0;
        end
        else
        begin
            if (vector_write)
                trap_vector <= handler_pc;
            if (csr_write && csr == 3'd1)
                trap_pc <= value;
            if (irq_enable_write)
                interrupt_enable <= value[0];
            if (irq_take)
            begin
                trap_active <= 1;
                trap_pc <= resume_pc;
                trap_cause <= 32'h8000000b;
                trap_value <= 0;
            end
            else if (live && fault)
            begin
                if (trap_active)
                    halted <= 1;
                else
                begin
                    trap_active <= 1;
                    trap_pc <= pc;
                    if (illegal)
                    begin
                        trap_cause <= 32'd2;
                        trap_value <= value;
                    end
                    else if (bad_target)
                    begin
                        trap_cause <= 32'd0;
                        trap_value <= target;
                    end
                    else
                    begin
                        trap_cause <=
                            (unit_class == `RD_CLASS_LOAD ? 32'd4 : 32'd6) +
                            {31'b0, data_access_fault};
                        trap_value <= value;
                    end
                end
            end
            else if (retire_valid && returning)
                trap_active <= 0;
        end
    end
`ifdef RISC_DOOM_CORE_FORMAL
`include "commit_properties.svh"
`endif
endmodule
