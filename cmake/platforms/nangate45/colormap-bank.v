// Nangate45 binding for one 256-byte colormap way.
module texel_colormap_bank
    (input wire clk, enable, write,
     input wire [5 : 0] addr,
     input wire [31 : 0] din,
     output wire [31 : 0] dout);
    fakeram45_64x32 sram(.clk(clk),
                         .ce_in(enable),
                         .we_in(write),
                         .addr_in(addr),
                         .wd_in(din),
                         .w_mask_in(32'hffffffff),
                         .rd_out(dout));
endmodule
