// Let every bank return unrelated data. Observe actual macro connections.
module fakeram45_1024x32
    (input wire clk, ce_in, we_in,
     input wire [9 : 0] addr_in,
     input wire [31 : 0] wd_in, w_mask_in,
     output wire [31 : 0] rd_out,
     output wire [107 : 0] pins);
    (* anyseq *) reg [31 : 0] arbitrary;
    assign rd_out = arbitrary;
    assign pins = {ce_in, we_in, addr_in, wd_in, w_mask_in, rd_out};
endmodule
