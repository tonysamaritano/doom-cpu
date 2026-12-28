// Each copy edge moves one staging entry to the active palette. A lookup
// returns the old active color on the next cycle, even during a copy.
module frame_palette
    (input wire clk, write,
     input wire [7 : 0] write_address,
     input wire [15 : 0] write_data,
     input wire copy,
     input wire [7 : 0] entry, index,
     output reg [15 : 0] pixel);
    reg [15 : 0] staging[0 : 255], colors[0 : 255];
    always @(posedge clk)
    begin
        if (write)
            staging[write_address] <= write_data;
        if (copy)
            colors[entry] <= staging[entry];
        pixel <= colors[index];
    end
endmodule
