// Functional model of the Nangate45 SRAM macro's synchronous masked port.
module fakeram45_1024x32
    (input wire clk, ce_in, we_in,
     input wire [9 : 0] addr_in,
     input wire [31 : 0] wd_in, w_mask_in,
     output reg [31 : 0] rd_out);
    reg [31 : 0] words[0 : 1023];
    always @(posedge clk)
        if (ce_in)
        begin
            if (we_in)
                words[addr_in] <=
                    (words[addr_in] & ~w_mask_in) | (wd_in & w_mask_in);
            else
                rd_out <= words[addr_in];
        end
endmodule
