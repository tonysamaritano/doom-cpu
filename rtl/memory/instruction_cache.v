// Direct mapped, one instruction per line. Backing storage is immutable until
// reset. Both interfaces complete every accepted request exactly once.
module instruction_cache
    #(parameter INDEX_BITS = 9)
    (input wire clk, reset, req_valid,
     output wire req_ready,
     input wire [31 : 0] req_addr,
     output wire rsp_valid,
     output wire [31 : 0] rsp_data,
     output wire mem_valid,
     input wire mem_ready,
     output wire [31 : 0] mem_addr,
     input wire mem_rsp_valid,
     input wire [31 : 0] mem_rsp_data);
    localparam IDLE = 0, LOOKUP = 1, REQUEST = 2, FILL = 3, INSTALL = 4,
               REPLAY = 5;
    reg [2 : 0] state;
    reg [31 : 0] address, saved_address, fill_data;
    reg saved;
    reg [(1 << INDEX_BITS) - 1 : 0] valid;
    wire [INDEX_BITS - 1 : 0] index = address[INDEX_BITS + 1 : 2];
    wire fill = state == FILL && mem_rsp_valid;
    wire install = state == INSTALL;
    wire replay = state == REPLAY;
    wire [63 : 0] entry;
    wire hit = valid[index] && entry[63 : 32] == (address >> (INDEX_BITS + 2));
    // There is room for a second request even if the current lookup misses.
    // On a miss, preserve its address and replay it after installing the fill.
    assign req_ready = !reset && (state == IDLE || state == LOOKUP);
    wire accept = req_ready && req_valid;
    assign rsp_valid = !reset && ((state == LOOKUP && hit) || fill);
    assign rsp_data = fill ? mem_rsp_data : entry[31 : 0];
    assign mem_valid = !reset && state == REQUEST;
    assign mem_addr = address;
    instruction_cache_bank #(.INDEX_BITS(INDEX_BITS))
        bank(.clk(clk),
             .enable(!reset && (install || replay || accept)),
             .write(install),
             .addr(install  ? index
                   : replay ? saved_address[INDEX_BITS + 1 : 2]
                            : req_addr[INDEX_BITS + 1 : 2]),
             .din({address >> (INDEX_BITS + 2), fill_data}),
             .dout(entry));

    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            valid <= 0;
            saved <= 0;
        end
        else
            case (state)
                IDLE, LOOKUP:
                    if (state == LOOKUP && !hit)
                    begin
                        saved <= accept;
                        if (accept)
                            saved_address <= req_addr;
                        state <= REQUEST;
                    end
                    else if (accept)
                    begin
                        address <= req_addr;
                        state <= LOOKUP;
                    end
                    else
                        state <= IDLE;
                REQUEST:
                    if (mem_ready)
                        state <= FILL;
                FILL:
                    if (fill)
                    begin
                        fill_data <= mem_rsp_data;
                        state <= INSTALL;
                    end
                INSTALL: begin
                    valid[index] <= 1;
                    state <= saved ? REPLAY : IDLE;
                end
                REPLAY: begin
                    address <= saved_address;
                    state <= LOOKUP;
                    saved <= 0;
                end
                default:
                    state <= IDLE;
            endcase
    end
endmodule

module instruction_cache_bank
    #(parameter INDEX_BITS = 9)
    (input wire clk, enable, write,
     input wire [INDEX_BITS - 1 : 0] addr,
     input wire [63 : 0] din,
     output reg [63 : 0] dout);
    reg [63 : 0] words[0 : (1 << INDEX_BITS) - 1];
    always @(posedge clk)
        if (enable)
        begin
            if (write)
                words[addr] <= din;
            else
                dout <= words[addr];
        end
endmodule
