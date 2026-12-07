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
     output wire req_write,
     output wire [31 : 0] req_addr,
     output wire [3 : 0] req_mask,
     output wire [31 : 0] req_data,
     input wire req_ready,
     input wire rsp_valid,
     input wire [31 : 0] rsp_data,

     output wire out_valid,
     output wire [31 : 0] out_data,
     output reg [31 : 0] out_addr,
     output reg out_illegal, out_misaligned,
     input wire out_ready);

    localparam [1 : 0] IDLE = 2'd0, OFFER = 2'd1, WAIT_RESPONSE = 2'd2,
                       HOLD_OUTPUT = 2'd3;

    reg [1 : 0] state;
    reg [3 : 0] operation;
    reg store;
    reg [3 : 0] held_mask;
    reg [31 : 0] held_store_data;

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
    wire issue_fault = illegal || misaligned;
    wire [3 : 0] issue_mask = access_mask << issue_addr[1 : 0];
    wire [31 : 0] shifted_issue_data = issue_data
                                       << {issue_addr[1 : 0], 3'b000};

    // Offer directly from issue, then replay the captured payload if stalled.
    wire idle = state == IDLE;
    assign issue_ready = !reset && idle;
    assign req_valid = !reset && (state == OFFER ||
                                  (idle && issue_valid && !issue_fault));
    assign req_addr = {idle ? issue_addr[31 : 2] : out_addr[31 : 2], 2'b00};
    assign req_write = idle ? issue_store : store;
    assign req_mask = idle ? issue_mask : held_mask;
    assign req_data = idle ? shifted_issue_data : held_store_data;
    wire response_arrived = state == WAIT_RESPONSE && rsp_valid;
    assign out_valid = !reset && (response_arrived || state == HOLD_OUTPUT);

    wire [31 : 0] load_data = rsp_data >> {out_addr[1 : 0], 3'b000};

    reg [31 : 0] extended_load, held_data;
    always @*
    begin
        case (operation)
            `RISC_DOOM_LSU_BYTE:
                extended_load = {{24{load_data[7]}}, load_data[7 : 0]};
            `RISC_DOOM_LSU_HALF:
                extended_load = {{16{load_data[15]}}, load_data[15 : 0]};
            `RISC_DOOM_LSU_BYTE_UNSIGNED:
                extended_load = {24'b0, load_data[7 : 0]};
            `RISC_DOOM_LSU_HALF_UNSIGNED:
                extended_load = {16'b0, load_data[15 : 0]};
            default:
                extended_load = load_data;
        endcase
    end
    wire [31 : 0] response_data = store ? 32'b0 : extended_load;
    assign out_data = response_arrived ? response_data : held_data;

    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            operation <= 4'b0;
            store <= 1'b0;
            held_mask <= 4'b0;
            held_store_data <= 32'b0;
            out_addr <= 32'b0;
            held_data <= 32'b0;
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
                        store <= issue_store;
                        held_mask <= issue_mask;
                        held_store_data <= shifted_issue_data;
                        out_addr <= issue_addr;
                        held_data <= 32'b0;
                        out_illegal <= illegal;
                        out_misaligned <= !illegal && misaligned;
                        state <= issue_fault ? HOLD_OUTPUT
                                 : req_ready ? WAIT_RESPONSE
                                             : OFFER;
                    end
                end

                OFFER: begin
                    if (req_ready)
                        state <= WAIT_RESPONSE;
                end

                WAIT_RESPONSE: begin
                    if (rsp_valid)
                    begin
                        if (!out_ready)
                            held_data <= response_data;
                        state <= out_ready ? IDLE : HOLD_OUTPUT;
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
