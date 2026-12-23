// Board-independent clock domains for the bootable Arty system. Instructions
// and data have separate registered offers. A single ordered data slot
// prevents a quick MMIO answer from passing a pending cache refill.
module arty_e1m1_soc
    #(parameter integer ENABLE_TP1 = 1, UART_CLKS_PER_BIT = 130,
      parameter integer I_INDEX_BITS = 10, D_INDEX_BITS = 9,
      parameter [31 : 0] RESET_PC = 0, DDR_BASE = 32'h20000000,
                         SCRATCH_BASE = 32'h10000000,
                         GRAPHICS_BASE = 32'h10040000, TP1_BASE = 32'h40000040,
                         UART_BASE = 32'h40000000, PERF_BASE = 32'h40000080)
    (input wire clk, reset, gfx_clk, gfx_reset, mem_clk, mem_reset, rx,
     output wire tx, halted, executing,
     output wire req_valid, req_write,
     input wire req_ready,
     output wire [23 : 0] req_addr,
     output wire [127 : 0] req_data,
     output wire [15 : 0] req_mask,
     input wire rsp_valid,
     input wire [127 : 0] rsp_data
`ifdef VERILATOR
     ,
     output wire retire_valid,
     output wire [31 : 0] retire_pc,
     output wire sim_draw
`endif
    );
`ifndef VERILATOR
    wire retire_valid;
    wire [31 : 0] retire_pc;
`endif
    wire unused_wb_write;
    wire [4 : 0] unused_wb_rd;
    wire [31 : 0] unused_wb_data;
    wire fetch, fetch_ready;
    wire [31 : 0] fetch_address;
    wire request, store;
    wire [31 : 0] data_address, store_data;
    wire [3 : 0] store_mask;
    reg busy, offered, response, fault;
    reg [31 : 0] load;
    reg instruction_valid;
    reg [31 : 0] instruction;
    wire ready = !reset && !busy;
    // The interlocked profile does not propagate a returning hit to EX.
    // Until the address has crossed the register, treat every data access
    // as potentially faulting. Only a successful reply permits more issue.
    // This ROM has no exception handler. Its first unmapped word reads
    // as an illegal instruction, making a trap halt instead of entering
    // the middle of the loader with the guest's stack and registers.
    risc_doom_core #(.RESET_PC(RESET_PC),
                     .RESET_TRAP_VECTOR(32'h00004000))
        core(.clk(clk),
             .reset(reset),
             .irq_external(1'b0),
             .imem_req_valid(fetch),
             .imem_req_ready(fetch_ready),
             .imem_req_addr(fetch_address),
             .imem_rsp_valid(instruction_valid),
             .imem_rsp_data(instruction),
             .dmem_req_valid(request),
             .dmem_req_ready(ready),
             .dmem_req_addr(data_address),
             .dmem_req_write(store),
             .dmem_req_mask(store_mask),
             .dmem_req_data(store_data),
             .dmem_req_can_fault(1'b1),
             .dmem_rsp_valid(response),
             .dmem_rsp_fault(fault),
             .dmem_rsp_data(load),
             .retire_valid(retire_valid),
             .retire_pc(retire_pc),
             .wb_write(unused_wb_write),
             .wb_rd(unused_wb_rd),
             .wb_data(unused_wb_data),
             .halted(halted));

    reg fetching;
    reg [31 : 0] pc;
    // Cover the entire fetch window, including stale DDR replies that
    // must drain before handing the instruction port back to the ROM.
    localparam integer FILL_BITS = $clog2(`RISC_DOOM_UARCH_FETCH_DEPTH + 1);
    reg [FILL_BITS - 1 : 0] filling;
    reg write;
    reg [31 : 0] address, data;
    reg [3 : 0] mask;
    wire code = pc[31 : 28] == DDR_BASE[31 : 28];
    wire external_data = address[31 : 28] == DDR_BASE[31 : 28];
    wire rom = address[31 : 14] == 0;
    wire scratch = address[31 : 16] == SCRATCH_BASE[31 : 16];
    wire graphics = address[31 : 18] == GRAPHICS_BASE[31 : 18];
    wire control = ENABLE_TP1 != 0 && address[31 : 6] == TP1_BASE[31 : 6];
    wire display = graphics || control;
    wire serial = address[31 : 3] == UART_BASE[31 : 3];
    wire counters = address[31 : 5] == PERF_BASE[31 : 5] && !write;
    wire invalid = !(external_data || rom || scratch || display || serial ||
                     counters);
    wire i_ready, d_ready, i_response, d_response, i_miss, d_miss;
    wire [31 : 0] i_data, d_data;
    wire i_accepted = fetching && code && i_ready;
    wire d_accepted = offered && external_data && d_ready;
    arty_cache #(.I_INDEX_BITS(I_INDEX_BITS),
                 .D_INDEX_BITS(D_INDEX_BITS))
        cache(.clk(clk),
              .reset(reset),
              .mem_clk(mem_clk),
              .mem_reset(mem_reset),
              .i_valid(fetching && code),
              .i_addr(pc),
              .i_ready(i_ready),
              .i_rsp_valid(i_response),
              .i_rsp_data(i_data),
              .d_valid(offered && external_data),
              .d_ready(d_ready),
              .d_write(write),
              .d_addr(address),
              .d_data(data),
              .d_mask(mask),
              .d_rsp_valid(d_response),
              .d_rsp_data(d_data),
              .i_miss(i_miss),
              .d_miss(d_miss),
              .req_valid(req_valid),
              .req_ready(req_ready),
              .req_write(req_write),
              .req_addr(req_addr),
              .req_data(req_data),
              .req_mask(req_mask),
              .rsp_valid(rsp_valid),
              .rsp_data(rsp_data));

    // One synchronous 16 KiB boot store. A literal load wins over a fetch.
    // A trap or redirect to ROM must drain stale DDR responses first.
    reg [31 : 0] boot[0 : 4095];
    initial
        $readmemh("boot.mem", boot);
    reg [31 : 0] boot_word;
    reg boot_response, boot_mapped;
    wire literal = offered && rom;
    wire boot_ready = !literal && filling == 0;
    wire take_boot = fetching && !code && boot_ready;
    assign fetch_ready = !reset && (!fetching || (code ? i_ready : boot_ready));
    always @(posedge clk)
    begin
        if (reset)
        begin
            fetching <= 0;
            filling <= 0;
            boot_response <= 0;
            instruction_valid <= 0;
        end
        else
        begin
            if (fetch_ready)
            begin
                fetching <= fetch;
                pc <= fetch_address;
            end
            filling <= filling + i_accepted - i_response;
            boot_response <= take_boot;
            boot_mapped <= pc[31 : 14] == 0;
            instruction_valid <= boot_response || i_response;
            instruction <= i_response ? i_data : boot_mapped ? boot_word : 0;
        end
        if (literal || take_boot)
            boot_word <= boot[literal ? address[13 : 2] : pc[13 : 2]];
    end

    wire local_response, uart_response, uart_ready;
    wire gfx_ready, gfx_response, gfx_fault;
    wire [31 : 0] local_data, uart_data, gfx_data, perf_data;
    sram #(.WORDS(16384))
        scratchpad(.clk(clk),
                   .reset(reset),
                   .req_valid(offered && scratch),
                   .req_write(write),
                   .word_address(address[15 : 2]),
                   .req_mask(mask),
                   .req_data(data),
                   .rsp_valid(local_response),
                   .rsp_data(local_data));
    uart #(.CLKS_PER_BIT(UART_CLKS_PER_BIT))
        console(.clk(clk),
                .reset(reset),
                .rx(rx),
                .tx(tx),
                .req_valid(offered && serial),
                .req_write(write),
                .req_word(address[2]),
                .req_mask(mask),
                .req_data(data),
                .req_ready(uart_ready),
                .rsp_valid(uart_response),
                .rsp_data(uart_data));
    arty_graphics #(.ENABLE_TP1(ENABLE_TP1),
                    .GRAPHICS_BASE(GRAPHICS_BASE))
        video(.clk(clk),
              .reset(reset),
              .gfx_clk(gfx_clk),
              .gfx_reset(gfx_reset),
              .req_valid(offered && display),
              .req_control(control),
              .req_ready(gfx_ready),
              .req_write(write),
              .req_addr(address),
              .req_mask(mask),
              .req_data(data),
              .rsp_valid(gfx_response),
              .rsp_fault(gfx_fault),
`ifdef VERILATOR
              .sim_draw(sim_draw),
`endif
              .rsp_data(gfx_data));

    reg d_wait, started;
    wire in_ddr = retire_pc[31 : 28] == DDR_BASE[31 : 28];
    assign executing = started;
    always @(posedge clk)
    begin
        if (reset)
        begin
            d_wait <= 0;
            started <= 0;
        end
        else
        begin
            if (retire_valid && in_ddr)
                started <= 1;
            if (d_accepted || d_response)
                d_wait <= d_accepted;
        end
    end
    arty_perf perf(.clk(clk),
                   .reset(reset),
                   .retire(retire_valid),
                   .in_ddr(in_ddr),
                   .read(offered && counters),
                   .word(address[4 : 2]),
                   .data(perf_data),
                   .i_accepted(i_accepted),
                   .i_miss(i_miss),
                   .i_wait(filling != 0 && !i_response),
                   .d_accepted(d_accepted),
                   .d_miss(d_miss),
                   .d_wait(d_wait && !d_response));

    reg immediate;
    wire accepted = external_data ? d_ready
                    : serial      ? uart_ready
                    : display     ? gfx_ready
                                  : 1'b1;
    wire answered = d_response || local_response || uart_response ||
                    gfx_response || immediate;
    always @(posedge clk)
    begin
        if (reset)
        begin
            busy <= 0;
            offered <= 0;
            response <= 0;
            immediate <= 0;
            fault <= 0;
        end
        else
        begin
            if (ready && request)
            begin
                busy <= 1;
                offered <= 1;
                {address, write, mask, data} <=
                    {data_address, store, store_mask, store_data};
            end
            if (offered && accepted)
                offered <= 0;
            immediate <= literal || (offered && (counters || invalid));
            response <= answered;
            if (answered)
            begin
                busy <= 0;
                fault <= invalid || (gfx_response && gfx_fault);
                load <= d_response       ? d_data
                        : local_response ? local_data
                        : uart_response  ? uart_data
                        : gfx_response   ? gfx_data
                        : counters       ? perf_data
                                         : boot_word;
            end
        end
    end
endmodule
