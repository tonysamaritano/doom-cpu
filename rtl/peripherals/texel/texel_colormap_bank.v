// One colormap way. Read data is registered and held until the next read.
module texel_colormap_bank
    (input wire clk, enable, write,
     input wire [5 : 0] addr,
     input wire [31 : 0] din,
     output reg [31 : 0] dout);
    reg [31 : 0] words[0 : 63];
    always @(posedge clk)
        if (enable)
        begin
            if (write)
                words[addr] <= din;
            else
                dout <= words[addr];
        end
`ifdef TEXEL_COLORMAP_BANK_FORMAL
`include "texel_colormap_bank_properties.svh"
`endif
endmodule
