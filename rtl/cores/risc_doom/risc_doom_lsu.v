`include "risc_doom_lsu_ops.vh"

// Issue an effective byte address and, for a store, its unshifted operand.
// Memory accepts one request and responds once on a later edge, for reads
// and writes alike. Issue only when the controller can commit the access,
// since stores and MMIO reads can have side effects.
// Shared synchronous reset cancels pending work without undoing an accepted
// store. The memory adapter must suppress responses to canceled requests.
module risc_doom_lsu
    (input wire clk, reset,
     input wire issue_valid, issue_store,
     input wire [3 : 0] issue_operation,
     input wire [31 : 0] issue_addr, issue_data,
     output wire issue_ready,

     output wire req_valid,
     output reg req_write,
     output wire [31 : 0] req_addr,
     output reg [3 : 0] req_mask,
     output reg [31 : 0] req_data,
     input wire req_ready,
     input wire rsp_valid,
     input wire [31 : 0] rsp_data,

     output wire out_valid,
     output reg [31 : 0] out_data, out_addr,
     output reg out_illegal, out_misaligned,
     input wire out_ready);

    localparam [1 : 0] IDLE = 2'd0, OFFER = 2'd1, WAIT_RESPONSE = 2'd2,
                       HOLD_OUTPUT = 2'd3;

    reg [1 : 0] state;
    reg [3 : 0] operation;

    reg [3 : 0] access_mask;
    reg misaligned;
    always @*
    begin
        misaligned = 1'b0;
        case (issue_operation)
            `RISC_DOOM_LSU_BYTE, `RISC_DOOM_LSU_BYTE_UNSIGNED:
                access_mask = 4'b0001;
            `RISC_DOOM_LSU_HALF, `RISC_DOOM_LSU_HALF_UNSIGNED: begin
                access_mask = 4'b0011;
                misaligned = issue_addr[0];
            end
            `RISC_DOOM_LSU_WORD: begin
                access_mask = 4'b1111;
                misaligned = |issue_addr[1 : 0];
            end
            default:
                access_mask = 4'b0000;
        endcase
    end

    wire load_only = issue_operation == `RISC_DOOM_LSU_BYTE_UNSIGNED ||
                     issue_operation == `RISC_DOOM_LSU_HALF_UNSIGNED;
    wire illegal = access_mask == 4'b0000 || (issue_store && load_only);

    assign issue_ready = !reset && state == IDLE;
    assign req_valid = !reset && state == OFFER;
    assign req_addr = {out_addr[31 : 2], 2'b00};
    assign out_valid = !reset && state == HOLD_OUTPUT;

    wire [31 : 0] load_data = rsp_data >> {out_addr[1 : 0], 3'b000};

    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            operation <= 4'b0;
            req_write <= 1'b0;
            req_mask <= 4'b0;
            req_data <= 32'b0;
            out_addr <= 32'b0;
            out_data <= 32'b0;
            out_illegal <= 1'b0;
            out_misaligned <= 1'b0;
        end
        else
        begin
            case (state)
                IDLE: begin
                    if (issue_valid)
                    begin
                        operation <= issue_operation;
                        req_write <= issue_store;
                        req_mask <= access_mask << issue_addr[1 : 0];
                        req_data <= issue_data << {issue_addr[1 : 0], 3'b000};
                        out_addr <= issue_addr;
                        out_data <= 32'b0;
                        out_illegal <= illegal;
                        out_misaligned <= !illegal && misaligned;
                        state <= (illegal || misaligned) ? HOLD_OUTPUT : OFFER;
                    end
                end

                OFFER: begin
                    if (req_ready)
                        state <= WAIT_RESPONSE;
                end

                WAIT_RESPONSE: begin
                    if (rsp_valid)
                    begin
                        if (!req_write)
                        begin
                            case (operation)
                                `RISC_DOOM_LSU_BYTE:
                                    out_data <=
                                        {{24{load_data[7]}}, load_data[7 : 0]};
                                `RISC_DOOM_LSU_HALF:
                                    out_data <= {{16{load_data[15]}},
                                                 load_data[15 : 0]};
                                `RISC_DOOM_LSU_BYTE_UNSIGNED:
                                    out_data <= {24'b0, load_data[7 : 0]};
                                `RISC_DOOM_LSU_HALF_UNSIGNED:
                                    out_data <= {16'b0, load_data[15 : 0]};
                                default:
                                    out_data <= load_data;
                            endcase
                        end
                        state <= HOLD_OUTPUT;
                    end
                end

                HOLD_OUTPUT: begin
                    if (out_ready)
                        state <= IDLE;
                end
            endcase
        end
    end
endmodule
