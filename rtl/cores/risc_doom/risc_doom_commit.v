`include "risc_doom_decode.vh"

// WB is the sole owner of traps, CSRs, register writeback and redirects.
// Payload inputs are meaningful only when valid. Flush also covers double
// fault.
module risc_doom_commit
    #(parameter [31 : 0] RESET_TRAP_VECTOR = 32'h100)
    (input wire clk, reset, valid, taken, data_misaligned,
     input wire [3 : 0] unit_class, operation,
     input wire [1 : 0] csr,
     input wire [4 : 0] rd,
     input wire [31 : 0] pc, value,
     output wire retire_valid, wb_write,
     output reg [31 : 0] wb_data,
     output wire flush, redirect_valid,
     output wire [31 : 0] redirect_pc,
     output reg halted);
    reg trap_active;
    reg [31 : 0] trap_vector, trap_pc, trap_cause, trap_value;
    wire system_op = unit_class == `RD_CLASS_SYSTEM;
    wire returning = system_op && operation == `RD_OP_TRET;
    wire illegal =
             unit_class == `RD_CLASS_ILLEGAL || (returning && !trap_active);
    wire [31 : 0] target = returning ? trap_pc : value;
    wire transfer = taken || returning;
    wire bad_target = transfer && target[1 : 0] != 0;
    wire fault = illegal || data_misaligned || bad_target;
    wire live = valid && !reset && !halted;
    assign retire_valid = live && !fault;
    assign wb_write = retire_valid && rd != 0;
    assign flush = live && (fault || transfer);
    assign redirect_valid = flush && !(fault && trap_active);
    assign redirect_pc = fault ? trap_vector : target;

    always @*
    begin
        wb_data = value;
        if (unit_class == `RD_CLASS_JUMP)
            wb_data = pc + 32'd4;
        else if (system_op)
        begin
            case (csr)
                2'd0:
                    wb_data = trap_vector;
                2'd1:
                    wb_data = trap_pc;
                2'd2:
                    wb_data = trap_cause;
                2'd3:
                    wb_data = trap_value;
            endcase
        end
    end

    always @(posedge clk)
    begin
        if (reset)
        begin
            halted <= 0;
            trap_active <= 0;
            trap_vector <= RESET_TRAP_VECTOR;
            trap_pc <= 0;
            trap_cause <= 0;
            trap_value <= 0;
        end
        else if (live)
        begin
            if (fault)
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
                            unit_class == `RD_CLASS_LOAD ? 32'd4 : 32'd6;
                        trap_value <= value;
                    end
                end
            end
            else if (returning)
                trap_active <= 0;
            else if (system_op && operation == `RD_OP_CSRW)
            begin
                // Decode accepts CSRW only for trap_vector and trap_pc.
                if (csr == 1)
                    trap_pc <= value;
                else
                    trap_vector <= {value[31 : 2], 2'b00};
            end
        end
    end
`ifdef RISC_DOOM_CORE_FORMAL
`include "commit_properties.svh"
`endif
endmodule
