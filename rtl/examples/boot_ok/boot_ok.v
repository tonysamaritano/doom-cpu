// Minimal boot system: reset ROM at 0, UART DATA/STATUS at 0x40000000/4.
module boot_ok
    (input wire clk, reset, rx,
     output wire tx, halted);
    wire fetch;
    wire [31 : 0] pc;
    reg fetched;
    reg [31 : 0] instruction;
    always @(posedge clk)
    begin
        fetched <= !reset && fetch;
        if (fetch)
        begin
            case (pc)
                0:
                    instruction <= 32'h40000285; // lui r5,0x40000
                4:
                    instruction <= 32'h04f00183; // addi r3,r0,'O'
                8:
                    instruction <= 32'h0000c08f; // jal r1,putc (+24)
                12:
                    instruction <= 32'h04b00183; // addi r3,r0,'K'
                16:
                    instruction <= 32'h0000808f; // jal r1,putc (+16)
                20:
                    instruction <= 32'h00a00183; // addi r3,r0,LF
                24:
                    instruction <= 32'h0000408f; // jal r1,putc (+8)
                28:
                    instruction <= 32'h0000000f; // idle: jal r0,idle
                32:
                    instruction <= 32'h0042b209; // putc: lbu r4,4(r5)
                36:
                    instruction <= 32'h00122203; // andi r4,r4,1
                40:
                    instruction <= 32'hfe020e0d; // beq r4,r0,putc (-8)
                44:
                    instruction <= 32'h0032800b; // sb r3,0(r5)
                48:
                    instruction <= 32'h00008011; // jalr r0,r1,0
                default:
                    instruction <= 0;
            endcase
        end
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
                        .imem_req_addr(pc),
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
