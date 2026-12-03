// Minimal boot system: reset ROM at 0, UART DATA/STATUS at 0x40000000/4.
module boot_ok
    (input wire clk, reset, rx,
     output wire tx, halted,
     output wire [31 : 0] rom_address,
     input wire [31 : 0] rom_data);
    wire fetch;
    reg fetched;
    reg [31 : 0] instruction;
    always @(posedge clk)
    begin
        fetched <= !reset && fetch;
        if (fetch)
            instruction <= rom_data;
    end
    wire request, write, uart_ready, uart_response;
    wire [31 : 0] address, store_data, uart_data;
    wire [3 : 0] mask;
    wire selected = address[31 : 3] == 29'h08000000;
    reg unmapped_response;
    always @(posedge clk)
        unmapped_response <= !reset && request && !selected;
    risc_doom_core core(.clk(clk),
                        .reset(reset),
                        .imem_req_valid(fetch),
                        .imem_req_ready(!reset),
                        .imem_req_addr(rom_address),
                        .imem_rsp_valid(fetched),
                        .imem_rsp_data(instruction),
                        .dmem_req_valid(request),
                        .dmem_req_write(write),
                        .dmem_req_addr(address),
                        .dmem_req_mask(mask),
                        .dmem_req_data(store_data),
                        .dmem_req_ready(selected ? uart_ready : !reset),
                        .dmem_rsp_valid(uart_response || unmapped_response),
                        .dmem_rsp_data(uart_response ? uart_data : 32'b0),
                        .retire_valid(),
                        .retire_pc(),
                        .wb_write(),
                        .wb_rd(),
                        .wb_data(),
                        .halted(halted));
    uart #(.CLKS_PER_BIT(16))
        serial(.clk(clk),
               .reset(reset),
               .rx(rx),
               .tx(tx),
               .req_valid(request && selected),
               .req_write(write),
               .req_word(address[2]),
               .req_mask(mask),
               .req_data(store_data),
               .req_ready(uart_ready),
               .rsp_valid(uart_response),
               .rsp_data(uart_data));
endmodule
