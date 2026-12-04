// External instruction ROM and memory-mapped peripherals.
module risc_doom_soc
    #(parameter integer ENABLE_UART0 = 0, ENABLE_SRAM0 = 0, ENABLE_ROM0 = 0,
      parameter [31 : 0] ROM0_BASE = 0, ROM0_MASK = 0,
      parameter [31 : 0] UART0_BASE = 0, UART0_MASK = 0,
      parameter [31 : 0] SRAM0_BASE = 0, SRAM0_MASK = 0,
      parameter integer UART0_CLKS_PER_BIT = 16)
    (input wire clk, reset, rx,
`ifdef VERILATOR
     output wire retire_valid,
     output wire [31 : 0] retire_pc,
`endif
     output wire tx, halted,
     output wire [31 : 0] rom_address,
     input wire [31 : 0] rom_data);
`ifndef VERILATOR
    wire retire_valid;
    wire [31 : 0] retire_pc;
`endif
    wire fetch;
    reg fetched;
    reg [31 : 0] instruction;
    wire request, write, uart_ready, uart_response;
    wire [31 : 0] address, store_data, uart_data;
    wire [3 : 0] mask;
    wire uart_selected =
             ENABLE_UART0 != 0 && (address & UART0_MASK) == UART0_BASE;
    wire sram_selected =
             ENABLE_SRAM0 != 0 && (address & SRAM0_MASK) == SRAM0_BASE;
    wire sram_response;
    wire [31 : 0] sram_data;
    wire [31 : 0] fetch_address;
    wire rom_selected = ENABLE_ROM0 != 0 && (address & ROM0_MASK) == ROM0_BASE;
    wire read_rom = request && rom_selected && !write;
    wire fetch_ready = !reset && !read_rom;
    reg rom_response;
    reg [31 : 0] rom_read_data;
    // Loads have priority on the shared ROM port. Fetch retries its held
    // request.
    assign rom_address = (read_rom ? address : fetch_address) - ROM0_BASE;
    always @(posedge clk)
    begin
        fetched <= fetch_ready && fetch;
        if (fetch_ready && fetch)
            instruction <=
                (ENABLE_ROM0 == 0 || (fetch_address & ROM0_MASK) == ROM0_BASE)
                    ? rom_data
                    : 0;
        rom_response <= !reset && read_rom;
        if (read_rom)
            rom_read_data <= rom_data;
    end
    reg unmapped_response;
    always @(posedge clk)
        unmapped_response <=
            !reset && request && !uart_selected && !sram_selected && !read_rom;
    risc_doom_core #(.RESET_PC(ROM0_BASE))
        core(.clk(clk),
             .reset(reset),
             .imem_req_valid(fetch),
             .imem_req_ready(fetch_ready),
             .imem_req_addr(fetch_address),
             .imem_rsp_valid(fetched),
             .imem_rsp_data(instruction),
             .dmem_req_valid(request),
             .dmem_req_write(write),
             .dmem_req_addr(address),
             .dmem_req_mask(mask),
             .dmem_req_data(store_data),
             .dmem_req_ready(uart_selected ? uart_ready : !reset),
             .dmem_rsp_valid(uart_response || sram_response || rom_response ||
                             unmapped_response),
             .dmem_rsp_data(uart_response   ? uart_data
                            : rom_response  ? rom_read_data
                            : sram_response ? sram_data
                                            : 32'b0),
             .retire_valid(retire_valid),
             .retire_pc(retire_pc),
             .wb_write(),
             .wb_rd(),
             .wb_data(),
             .halted(halted));
    generate
        if (ENABLE_UART0 != 0)
        begin : with_uart0
            uart #(.CLKS_PER_BIT(UART0_CLKS_PER_BIT))
                serial(.clk(clk),
                       .reset(reset),
                       .rx(rx),
                       .tx(tx),
                       .req_valid(request && uart_selected),
                       .req_write(write),
                       .req_word(address[2]),
                       .req_mask(mask),
                       .req_data(store_data),
                       .req_ready(uart_ready),
                       .rsp_valid(uart_response),
                       .rsp_data(uart_data));
        end
        else
        begin : without_uart0
            assign tx = 1'b1;
            assign uart_ready = 1'b0;
            assign uart_response = 1'b0;
            assign uart_data = 32'b0;
        end
        if (ENABLE_SRAM0 != 0)
        begin : with_sram0
            localparam WORDS = ((~SRAM0_MASK) >> 2) + 1;
            sram #(.WORDS(WORDS))
                ram(.clk(clk),
                    .reset(reset),
                    .req_valid(request && sram_selected),
                    .req_write(write),
                    .word_address(address[$clog2(WORDS) + 1 : 2]),
                    .req_mask(mask),
                    .req_data(store_data),
                    .rsp_valid(sram_response),
                    .rsp_data(sram_data));
        end
        else
        begin : without_sram0
            assign sram_response = 1'b0;
            assign sram_data = 32'b0;
        end
    endgenerate
endmodule
