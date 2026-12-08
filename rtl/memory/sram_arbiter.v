// Fixed-priority arbitration for single-port, one-cycle SRAM. Requester zero
// has highest priority and occupies the lowest bits of each packed payload.
// The SRAM accepts one request every cycle and responds to stores and loads.
module sram_arbiter
    #(parameter integer REQUESTERS = 3)
    (input wire clk, reset,
     input wire [REQUESTERS - 1 : 0] req_valid, req_write,
     input wire [32 * REQUESTERS - 1 : 0] req_addr, req_data,
     input wire [4 * REQUESTERS - 1 : 0] req_mask,
     output wire [REQUESTERS - 1 : 0] req_ready, rsp_valid,
     output wire [31 : 0] rsp_data,
     output wire ram_req_valid,
     output reg ram_req_write,
     output reg [31 : 0] ram_req_addr, ram_req_data,
     output reg [3 : 0] ram_req_mask,
     input wire ram_rsp_valid,
     input wire [31 : 0] ram_rsp_data);
    // Readiness depends only on higher-priority offers and reset. The
    // response to an older request provides no credit or priority.
    assign req_ready[0] = !reset;
    genvar rank;
    generate
        for (rank = 1; rank < REQUESTERS; rank = rank + 1)
        begin : priority_rank
            assign req_ready[rank] = !reset && !(|req_valid[rank - 1 : 0]);
        end
    endgenerate

    wire [REQUESTERS - 1 : 0] accepted = req_valid & req_ready;
    assign ram_req_valid = |accepted;
    integer requester;
    always @*
    begin
        ram_req_write = 1'b0;
        ram_req_addr = 32'b0;
        ram_req_data = 32'b0;
        ram_req_mask = 4'b0;
        for (requester = 0; requester < REQUESTERS; requester = requester + 1)
        begin
            if (accepted[requester])
            begin
                ram_req_write = req_write[requester];
                ram_req_addr = req_addr[32 * requester +: 32];
                ram_req_data = req_data[32 * requester +: 32];
                ram_req_mask = req_mask[4 * requester +: 4];
            end
        end
    end

    reg [REQUESTERS - 1 : 0] owner;
    always @(posedge clk)
        owner <= accepted;
    assign rsp_valid = owner & {REQUESTERS{!reset && ram_rsp_valid}};
    assign rsp_data = ram_rsp_data;
endmodule
