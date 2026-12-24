`include "risc_doom_lsu_ops.vh"

// Reserve an entry on acceptance and match responses in request order.
// The source retains its issue packet while issue_ready is low. A completion
// credit returns at the edge that consumes the result.
module risc_doom_lsu
    #(parameter integer OUTSTANDING = 2, LOAD_BYPASS = 1, LSU_OFFER = 1)
    (input wire clk, reset,
     input wire issue_valid, issue_store, issue_can_fault,
     input wire [3 : 0] issue_operation,
     input wire [31 : 0] issue_addr, issue_data,
     output wire issue_ready, issue_available,
     output wire busy,

     output wire req_valid,
     output wire req_write,
     output wire [31 : 0] req_addr,
     output wire [3 : 0] req_mask,
     output wire [31 : 0] req_data,
     input wire req_ready,
     input wire rsp_valid, rsp_fault,
     input wire [31 : 0] rsp_data,

     output wire out_valid,
     output wire [31 : 0] out_data, out_addr,
     output wire out_illegal, out_misaligned, out_access_fault,
     input wire out_ready);

    localparam INDEX_BITS = OUTSTANDING > 1 ? $clog2(OUTSTANDING) : 1;
    localparam integer LAST_ENTRY = OUTSTANDING - 1;
    localparam [INDEX_BITS - 1 : 0] LAST_INDEX = LAST_ENTRY[INDEX_BITS - 1 : 0];
    reg [INDEX_BITS - 1 : 0] head, tail, response_slot, serial_slot;
    reg [OUTSTANDING - 1 : 0] pending, waiting;
    reg serializing;

    reg [31 : 0] addresses[0 : OUTSTANDING - 1];
    reg [3 : 0] operations[0 : OUTSTANDING - 1];
    reg [OUTSTANDING - 1 : 0] stores, illegal_ops, misaligned_ops,
                              access_faults;
    reg [31 : 0] responses[0 : OUTSTANDING - 1];

    function [INDEX_BITS - 1 : 0] next_slot;
        input [INDEX_BITS - 1 : 0] slot;
        begin
            next_slot = slot == LAST_INDEX ? 0 : slot + 1'b1;
        end
    endfunction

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

    // Local faults are ordered behind every older access. A faultable bus
    // request can follow guaranteed accesses, then blocks all further issue
    // until its own completion transfers.
    assign busy = |pending;
    wire can_issue = !(&pending) && !serializing;
    wire bus_candidate = !reset && can_issue && issue_valid && !issue_fault;
    wire [29 : 0] aligned_word = issue_addr[31 : 2];
    wire [3 : 0] shifted_mask = access_mask << issue_addr[1 : 0];
    wire [31 : 0] shifted_data = issue_data << {issue_addr[1 : 0], 3'b000};
    wire bus_ready;

    generate
        if (LSU_OFFER != 0)
        begin : issue_edge
            assign bus_ready = req_ready;
            assign req_valid = bus_candidate;
            assign req_addr = {aligned_word, 2'b00};
            assign req_write = issue_store;
            assign req_mask = shifted_mask;
            assign req_data = shifted_data;
        end
        else
        begin : registered_offer
            reg staged;
            reg [66 : 0] request;
            assign bus_ready = staged && req_ready;
            assign req_valid = bus_candidate && staged;
            assign {req_addr[31 : 2], req_write, req_mask, req_data} = request;
            assign req_addr[1 : 0] = 2'b00;
            always @(posedge clk)
            begin
                if (reset || !bus_candidate)
                    staged <= 0;
                else if (!staged)
                begin
                    staged <= 1;
                    request <=
                        {aligned_word, issue_store, shifted_mask, shifted_data};
                end
                else if (req_ready)
                    staged <= 0;
            end
        end
    endgenerate

    // The pipeline may check capacity during reset. Only issue_ready can
    // acknowledge a transfer, and it stays low until reset is released.
    assign issue_available = can_issue && (issue_fault ? !busy : bus_ready);
    assign issue_ready = !reset && issue_available;

    wire push = issue_valid && issue_ready;
    wire response_arrived = !reset && rsp_valid && waiting[response_slot];
    wire completion_ready;
    wire [31 : 0] word;
    generate
        if (LOAD_BYPASS != 0)
        begin : response_edge
            wire direct_response = response_arrived && response_slot == head;
            assign completion_ready = !waiting[head] || direct_response;
            assign out_access_fault =
                       direct_response ? rsp_fault : access_faults[head];
            assign word = direct_response ? rsp_data : responses[head];
        end
        else
        begin : registered_response
            assign completion_ready = !waiting[head];
            assign out_access_fault = access_faults[head];
            assign word = responses[head];
        end
    endgenerate

    assign out_valid = !reset && pending[head] && completion_ready;
    wire pop = out_valid && out_ready;
    assign out_addr = addresses[head];
    assign out_illegal = illegal_ops[head];
    assign out_misaligned = misaligned_ops[head];

    wire [31 : 0] load_data = word >> {out_addr[1 : 0], 3'b000};
    reg [31 : 0] extended_load;
    always @*
    begin
        case (operations[head])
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
    assign out_data = (stores[head] || out_illegal || out_misaligned ||
                       out_access_fault)
                          ? 32'b0
                          : extended_load;

    always @(posedge clk)
    begin
        if (reset)
        begin
            head <= 0;
            tail <= 0;
            response_slot <= 0;
            pending <= 0;
            waiting <= 0;
            serializing <= 0;
        end
        else
        begin
            if (pop)
            begin
                pending[head] <= 0;
                head <= next_slot(head);
                if (serializing && head == serial_slot)
                    serializing <= 0;
            end
            if (push)
            begin
                pending[tail] <= 1;
                waiting[tail] <= !issue_fault;
                addresses[tail] <= issue_addr;
                operations[tail] <= issue_operation;
                stores[tail] <= issue_store;
                illegal_ops[tail] <= illegal;
                misaligned_ops[tail] <= !illegal && misaligned;
                access_faults[tail] <= 0;
                if (issue_fault || issue_can_fault)
                begin
                    serial_slot <= tail;
                    serializing <= 1;
                end
                tail <= next_slot(tail);
            end
            if (response_arrived)
            begin
                waiting[response_slot] <= 0;
                responses[response_slot] <= rsp_data;
                access_faults[response_slot] <= rsp_fault;
            end
            if (response_arrived || (push && issue_fault))
                response_slot <= next_slot(response_slot);
        end
    end
`ifdef RISC_DOOM_LSU_FORMAL
`include "lsu_properties.svh"
`endif
endmodule
