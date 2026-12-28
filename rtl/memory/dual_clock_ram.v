// The graphics clock captures the image. The CPU clock reads it only
// after ownership transfers, so the two ports never access it together.
module dual_clock_ram
    (input wire write_clk, write,
     input wire [13 : 0] write_address,
     input wire [31 : 0] write_data,
     input wire read_clk, read,
     input wire [13 : 0] read_address,
     output reg [31 : 0] read_data);
    reg [31 : 0] words[0 : 16383];
    always @(posedge write_clk)
        if (write)
            words[write_address] <= write_data;
    always @(posedge read_clk)
        if (read)
            read_data <= words[read_address];
endmodule
