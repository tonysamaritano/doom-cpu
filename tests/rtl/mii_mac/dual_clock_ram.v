// Adversarial packet RAM. The bench drives coincident edges during the
// last transfers. A same-word collision cannot return the new data.
module dual_clock_ram
    #(parameter integer ADDR_BITS = 14, CONTINUOUS_READ = 0)
    (input wire write_clk, write,
     input wire [ADDR_BITS - 1 : 0] write_address,
     input wire [31 : 0] write_data,
     input wire read_clk, read,
     input wire [ADDR_BITS - 1 : 0] read_address,
     output reg [31 : 0] read_data);
    reg [31 : 0] words[0 : (1 << ADDR_BITS) - 1];
    always @(posedge write_clk)
        if (write)
            words[write_address] <= write_data;
    always @(posedge read_clk)
    begin
        if (CONTINUOUS_READ == 0 || !read)
        begin
            $display("Packet RAM requires continuous reads");
            $stop;
        end
        if (write_clk && write && write_address == read_address)
        begin
            $display("Overlap %m");
            read_data <= ~write_data;
        end
        else
            read_data <= words[read_address];
    end
endmodule
