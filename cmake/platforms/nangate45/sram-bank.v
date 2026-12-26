// Nangate45 binding for the SoC data SRAM: one 1024x32 macro per 4 KiB.
// The address's upper bits select a bank; byte lanes become bit masks.
module sram
    #(parameter integer WORDS = 4096)
    (input wire clk, reset, req_valid, req_write,
     input wire [$clog2(WORDS) - 1 : 0] word_address,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire rsp_valid,
     output wire [31 : 0] rsp_data);
    localparam integer BANKS = WORDS / 1024;
    localparam integer SELECT = BANKS > 1 ? $clog2(BANKS) : 1;
    generate
        if (WORDS < 1024 || WORDS % 1024 != 0 || (BANKS & (BANKS - 1)) != 0)
        begin : unsupported
            unsupported_sram_geometry invalid();
        end
    endgenerate

    reg pending;
    always @(posedge clk)
        pending <= !reset && req_valid;
    assign rsp_valid = !reset && pending;

    wire access = !reset && req_valid && req_mask != 0;
    wire [SELECT - 1 : 0] bank = BANKS > 1
                                     ? word_address[$clog2(WORDS) - 1 -: SELECT]
                                     : {SELECT{1'b0}};
    reg [SELECT - 1 : 0] read_bank;
    always @(posedge clk)
        if (access && !req_write)
            read_bank <= bank;
    wire [31 : 0] mask = {{8{req_mask[3]}},
                          {8{req_mask[2]}},
                          {8{req_mask[1]}},
                          {8{req_mask[0]}}};
    wire [32 * BANKS - 1 : 0] banks_out;
`ifdef SRAM_BANK_FORMAL
`include "bank_properties.svh"
`endif
    genvar index;
    generate
        for (index = 0; index < BANKS; index = index + 1)
        begin : bank_macro
            fakeram45_1024x32 ram(.clk(clk),
`ifdef SRAM_BANK_FORMAL
                                  .pins(pins[108 * index +: 108]),
`endif
                                  .ce_in(access && bank == index),
                                  .we_in(req_write),
                                  .addr_in(word_address[9 : 0]),
                                  .wd_in(req_data),
                                  .w_mask_in(mask),
                                  .rd_out(banks_out[32 * index +: 32]));
        end
    endgenerate
    assign rsp_data = banks_out[32 * read_bank +: 32];
endmodule
