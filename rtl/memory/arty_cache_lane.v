// One byte of each 128-bit beat, four beats per cache line. The CPU port
// reads or updates on clk. The independent fill port writes on mem_clk.
// The bank waits for the final fill write before reusing its CPU port.
module arty_cache_lane
    #(parameter integer INDEX_BITS = 10)
    (input wire clk,
     input wire read, write,
     input wire [INDEX_BITS + 1 : 0] addr,
     input wire [7 : 0] data,
     output reg [7 : 0] value,
     input wire mem_clk, fill,
     input wire [INDEX_BITS + 1 : 0] fill_addr,
     input wire [7 : 0] fill_data);
    /* verilator lint_off MULTIDRIVEN */
    reg [7 : 0] bytes[0 : (1 << (INDEX_BITS + 2)) - 1];
    /* verilator lint_on MULTIDRIVEN */
    always @(posedge mem_clk)
        if (fill)
            bytes[fill_addr] <= fill_data;
    always @(posedge clk)
        if (write)
            bytes[addr] <= data;
        else if (read)
            value <= bytes[addr];
endmodule
