// Single-port synchronous RAM. Each line stores one valid bit and the tag
// above its index and six-bit byte offset in the 28-bit DDR address.
module arty_cache_tags
    #(parameter integer INDEX_BITS = 10)
    (input wire clk,
     input wire read, write,
     input wire [INDEX_BITS - 1 : 0] addr,
     input wire [22 - INDEX_BITS : 0] data,
     output reg [22 - INDEX_BITS : 0] value);
    reg [22 - INDEX_BITS : 0] tags[0 : (1 << INDEX_BITS) - 1];
    always @(posedge clk)
        if (write)
            tags[addr] <= data;
        else if (read)
            value <= tags[addr];
endmodule
