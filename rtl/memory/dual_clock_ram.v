// Independent clocks, one registered read. A read overlapping a write
// to the same address returns an undefined value. The reader must ignore
// it and read again after the writer transfers ownership.
// Continuous readers must also tie read high.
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
    generate
        if (CONTINUOUS_READ != 0)
        begin : prefetch
            wire unused = read;
            always @(posedge read_clk)
                read_data <= words[read_address];
        end
        else
        begin : enabled
            always @(posedge read_clk)
                if (read)
                    read_data <= words[read_address];
        end
    endgenerate
endmodule
