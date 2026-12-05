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
    localparam IDLE = 0, LOOKUP = 1, REQUEST = 2, FILL = 3;
    reg [1 : 0] state;
    reg [31 : 0] address;
    reg [(1 << INDEX_BITS) - 1 : 0] valid;
    wire [INDEX_BITS - 1 : 0] index = address[INDEX_BITS + 1 : 2];
    wire [63 : 0] entry;
    wire fill = state == FILL && mem_rsp_valid && !reset;
    wire hit = valid[index] && entry[63 : 32] == (address >> (INDEX_BITS + 2));
    assign req_ready = !reset && (state == IDLE || (state == LOOKUP && hit));
    assign rsp_valid = !reset && ((state == LOOKUP && hit) || fill);
    assign rsp_data = fill ? mem_rsp_data : entry[31 : 0];
    assign mem_valid = !reset && state == REQUEST;
    assign mem_addr = address;
    instruction_cache_bank #(.INDEX_BITS(INDEX_BITS))
        bank(.clk(clk),
             .enable(fill || (req_ready && req_valid)),
             .write(fill),
             .addr(fill ? index : req_addr[INDEX_BITS + 1 : 2]),
             .din({address >> (INDEX_BITS + 2), mem_rsp_data}),
             .dout(entry));
    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            valid <= 0;
        end
        else if (req_valid && req_ready)
        begin
            address <= req_addr;
            state <= LOOKUP;
        end
        else
            case (state)
                LOOKUP:
                    state <= hit ? IDLE : REQUEST;
                REQUEST:
                    if (mem_ready)
                        state <= FILL;
                FILL:
                    if (fill)
                    begin
                        valid[index] <= 1;
                        state <= IDLE;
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
