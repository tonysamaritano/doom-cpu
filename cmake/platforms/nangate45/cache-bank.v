// The Nangate45 physical configuration selects a 512-row bank.
module instruction_cache_bank
    #(parameter INDEX_BITS = 9)
    (input clk, enable, write,
     input [INDEX_BITS - 1 : 0] addr,
     input [63 : 0] din,
     output [63 : 0] dout);
    generate
        if (INDEX_BITS != 9)
        begin : unsupported
            unsupported_cache_bank_geometry invalid();
        end
    endgenerate
    fakeram45_512x64 sram(.clk(clk),
                          .ce_in(enable),
                          .we_in(write),
                          .addr_in(addr),
                          .wd_in(din),
                          .w_mask_in(64'hffffffffffffffff),
                          .rd_out(dout));
endmodule
