// Physical timing environment for an already mapped core. Address bits
// [10:2] select a word in each bank. Upper address bits remain timed at the
// boundary for bank selection by a system integrator. The external memory
// controller supplies registered ready, response-valid and fault signals.
module core_sram_fixture
    (input clk, reset, irq_external,
     input imem_req_ready, imem_rsp_valid,
     input dmem_req_ready, dmem_req_can_fault,
     input dmem_rsp_valid, dmem_rsp_fault,
     output imem_req_valid, dmem_req_valid, dmem_req_write,
     output [31 : 0] imem_req_addr, dmem_req_addr, dmem_req_data,
     output [3 : 0] dmem_req_mask,
     output retire_valid, wb_write, halted,
     output [31 : 0] retire_pc, wb_data,
     output [4 : 0] wb_rd);
    wire [63 : 0] instruction_word, data_word;
    wire read_instruction, access_data;
    // Explicit tie cell keeps unused macro write pins on routable signal nets.
    wire zero;
    LOGIC0_X1 disabled_write(.Z(zero));
    wire [7 : 0] zero_byte;
    assign zero_byte = {zero, zero, zero, zero, zero, zero, zero, zero};
    wire [31 : 0] zero_word;
    assign zero_word = {zero_byte, zero_byte, zero_byte, zero_byte};
    AND2_X1 i_accept(.A1(imem_req_valid),
                     .A2(imem_req_ready),
                     .ZN(read_instruction));
    AND2_X1 d_accept(.A1(dmem_req_valid),
                     .A2(dmem_req_ready),
                     .ZN(access_data));
    fakeram45_512x64 instruction_sram(.clk(clk),
                                      .ce_in(read_instruction),
                                      .we_in(zero),
                                      .addr_in(imem_req_addr[10 : 2]),
                                      .wd_in({zero_word, zero_word}),
                                      .w_mask_in({zero_word, zero_word}),
                                      .rd_out(instruction_word));
    fakeram45_512x64
        data_sram(.clk(clk),
                  .ce_in(access_data),
                  .we_in(dmem_req_write),
                  .addr_in(dmem_req_addr[10 : 2]),
                  .wd_in({zero_word, dmem_req_data}),
                  .w_mask_in(
                      {zero_word,        dmem_req_mask[3], dmem_req_mask[3],
                       dmem_req_mask[3], dmem_req_mask[3], dmem_req_mask[3],
                       dmem_req_mask[3], dmem_req_mask[3], dmem_req_mask[3],
                       dmem_req_mask[2], dmem_req_mask[2], dmem_req_mask[2],
                       dmem_req_mask[2], dmem_req_mask[2], dmem_req_mask[2],
                       dmem_req_mask[2], dmem_req_mask[2], dmem_req_mask[1],
                       dmem_req_mask[1], dmem_req_mask[1], dmem_req_mask[1],
                       dmem_req_mask[1], dmem_req_mask[1], dmem_req_mask[1],
                       dmem_req_mask[1], dmem_req_mask[0], dmem_req_mask[0],
                       dmem_req_mask[0], dmem_req_mask[0], dmem_req_mask[0],
                       dmem_req_mask[0], dmem_req_mask[0], dmem_req_mask[0]}),
                  .rd_out(data_word));
    risc_doom_core core(.clk(clk),
                        .reset(reset),
                        .irq_external(irq_external),
                        .imem_req_valid(imem_req_valid),
                        .imem_req_ready(imem_req_ready),
                        .imem_req_addr(imem_req_addr),
                        .imem_rsp_valid(imem_rsp_valid),
                        .imem_rsp_data(instruction_word[31 : 0]),
                        .dmem_req_valid(dmem_req_valid),
                        .dmem_req_ready(dmem_req_ready),
                        .dmem_req_write(dmem_req_write),
                        .dmem_req_addr(dmem_req_addr),
                        .dmem_req_data(dmem_req_data),
                        .dmem_req_mask(dmem_req_mask),
                        .dmem_req_can_fault(dmem_req_can_fault),
                        .dmem_rsp_valid(dmem_rsp_valid),
                        .dmem_rsp_data(data_word[31 : 0]),
                        .dmem_rsp_fault(dmem_rsp_fault),
                        .retire_valid(retire_valid),
                        .retire_pc(retire_pc),
                        .wb_write(wb_write),
                        .wb_rd(wb_rd),
                        .wb_data(wb_data),
                        .halted(halted));
endmodule
