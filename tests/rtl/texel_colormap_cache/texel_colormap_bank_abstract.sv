// A hit samples an arbitrary word. A stalled response retains that sample.
// Writes also leave dout arbitrary, so the cache cannot depend on any
// vendor's read-during-write behaviour.
module texel_colormap_bank
    (input wire clk, enable, write,
     input wire [5 : 0] addr,
     input wire [31 : 0] din,
     output reg [31 : 0] dout);
    (* anyseq *) reg [31 : 0] read_data;
    always @(posedge clk)
        if (enable)
            dout <= read_data;
endmodule
