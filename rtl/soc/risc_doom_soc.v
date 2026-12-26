// External instruction ROM and memory-mapped peripherals.
module risc_doom_soc
    #(parameter integer ENABLE_UART0 = 0, ENABLE_SRAM0 = 0, ENABLE_ROM0 = 0,
      parameter integer ENABLE_SPI0 = 0, ENABLE_DMA0 = 0, ENABLE_TP0 = 0,
      parameter integer ENABLE_TP1 = 0,
      parameter integer SPI0_HALF_PERIOD = 2,
      parameter [31 : 0] SPI0_BASE = 0, SPI0_MASK = 0, DMA0_BASE = 0,
                         DMA0_MASK = 0,
      parameter [31 : 0] TP0_BASE = 0, TP0_MASK = 0, TP1_BASE = 0, TP1_MASK = 0,
      parameter [31 : 0] ROM0_BASE = 0, ROM0_MASK = 0,
      parameter [31 : 0] UART0_BASE = 0, UART0_MASK = 0,
      parameter [31 : 0] SRAM0_BASE = 0, SRAM0_MASK = 0,
      parameter integer UART0_CLKS_PER_BIT = 16,
      parameter [31 : 0] CORE_RESET_PC = ROM0_BASE,
                         CORE_RESET_TRAP_VECTOR = 32'h100)
    (input wire clk, reset, rx, spi_miso,
     output wire spi_sclk, spi_mosi, spi_cs_n, spi_dc,
`ifdef VERILATOR
     output wire retire_valid,
     output wire [31 : 0] retire_pc,
     output wire sim_texel_busy, sim_texel_status_poll,
     output wire sim_texel_submit_stall, sim_texel_pixel_busy,
                 sim_texel_setup_busy,
     output wire [2 : 0] sim_sram_grants,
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
    wire request, ready, write, uart_ready, uart_response;
    wire [31 : 0] address, store_data, uart_data;
    wire [3 : 0] mask;
    wire rom_selected, uart_selected, sram_selected, spi_selected, dma_selected;
    wire tp0_selected, tp1_selected;
    wire texel_selected = tp0_selected || tp1_selected;
    wire fetch_rom;
    wire [5 : 0] unused_fetch;
    wire cpu_io = uart_selected || spi_selected;
    wire spi_ready, spi_response, dma_ready, dma_response, dma_irq;
    wire [31 : 0] spi_data, dma_data;
    wire io_valid, io_cpu_ready, io_cpu_response, io_dma;
    wire [31 : 0] dma_destination, dma_read_address;
    wire [7 : 0] dma_byte;
    wire dma_read, dma_read_ready, dma_read_response, dma_tx, dma_tx_ready;
    wire dma_uart = ENABLE_UART0 != 0 && dma_destination == UART0_BASE;
    wire dma_spi = ENABLE_SPI0 != 0 && dma_destination == SPI0_BASE;
    wire io_uart = io_dma ? dma_uart : uart_selected;
    wire io_spi = io_dma ? dma_spi : spi_selected;
    wire io_ready = io_uart ? uart_ready : spi_ready;
    wire io_write = io_dma || write;
    wire [1 : 0] io_word = io_dma ? 2'b00 : address[3 : 2];
    wire [3 : 0] io_mask = io_dma ? 4'b0001 : mask;
    wire [31 : 0] io_data = io_dma ? {24'b0, dma_byte} : store_data;
    wire tp0_ready, tp0_can_fault, tp0_response, tp0_fault;
    wire [31 : 0] tp0_data;
    wire tp0_sram_request, tp0_sram_write, tp0_sram_ready, tp0_sram_response;
    wire [31 : 0] tp0_sram_address, tp0_sram_data;
    wire [3 : 0] tp0_sram_mask;
    wire sram_snoop_valid;
    wire [31 : 8] sram_snoop_base;
    wire [3 : 0] sram_snoop_mask;
    wire sram_ready, sram_response;
    // ROM is always ready. Peripheral readiness comes from arbitration and
    // device state, never from a reply.
    assign ready = !reset && (cpu_io           ? io_cpu_ready
                              : dma_selected   ? dma_ready
                              : texel_selected ? tp0_ready
                              : sram_selected  ? sram_ready
                                               : 1'b1);
`ifdef VERILATOR
    // Count accepted requests at the same edge as the SRAM arbiter.
    assign sim_sram_grants = {tp0_sram_request && tp0_sram_ready,
                              dma_read && dma_read_ready,
                              request && sram_selected && sram_ready};
    // STATUS is the only legal texel register read.
    assign sim_texel_status_poll =
               request && ready && texel_selected && !write && !tp0_can_fault;
    // A GO held by a full queue stalls the CPU's ordered data port.
    assign sim_texel_submit_stall = request && !ready && texel_selected;
`endif
    wire [31 : 0] sram_data;
    wire [31 : 0] fetch_address;
    wire mapped = rom_selected || sram_selected || cpu_io || dma_selected ||
                  texel_selected;
    wire read_rom = !reset && request && rom_selected && !write;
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
            instruction <= (ENABLE_ROM0 == 0 || fetch_rom) ? rom_data : 0;
        rom_response <= read_rom;
        if (read_rom)
            rom_read_data <= rom_data;
    end
    // All destinations respond one cycle after acceptance. Response sources
    // identify the previous request while a new request can select any target.
    reg rom_store_response, fault_response;
    always @(posedge clk)
    begin
        rom_store_response <= request && ready && rom_selected && write;
        fault_response <= request && ready && !mapped;
    end
    // First five slots always acknowledge a legal LSU request. TP0/TP1
    // qualify the current operation with their own permission decoder.
    risc_doom_system #(.RESET_PC(CORE_RESET_PC),
                       .RESET_TRAP_VECTOR(CORE_RESET_TRAP_VECTOR),
                       .SLOTS(7),
                       .BASES({TP1_BASE, TP0_BASE, DMA0_BASE, SPI0_BASE,
                               UART0_BASE, SRAM0_BASE, ROM0_BASE}),
                       .MASKS({TP1_MASK, TP0_MASK, DMA0_MASK, SPI0_MASK,
                               UART0_MASK, SRAM0_MASK, ROM0_MASK}),
                       .ENABLED({ENABLE_TP1 != 0, ENABLE_TP0 != 0,
                                 ENABLE_DMA0 != 0, ENABLE_SPI0 != 0,
                                 ENABLE_UART0 != 0, ENABLE_SRAM0 != 0,
                                 ENABLE_ROM0 != 0}),
                       .NO_FAULT(7'b0011111))
        processor(.clk(clk),
                  .reset(reset),
                  .irq(dma_irq),
                  .pc(fetch_address),
                  .held_address(32'b0),
                  .code({unused_fetch, fetch_rom}),
                  .live({tp1_selected, tp0_selected, dma_selected, spi_selected,
                         uart_selected, sram_selected, rom_selected}),
                  .held(),
                  .permitted({{2{!tp0_can_fault}}, 5'b0}),
                  .fetch(fetch),
                  .fetch_ready(fetch_ready),
                  .fetch_address(fetch_address),
                  .instruction_valid(fetched),
                  .instruction(instruction),
                  .request(request),
                  .store(write),
                  .data_address(address),
                  .store_mask(mask),
                  .store_data(store_data),
                  .ready(ready),
                  .response(!reset &&
                            (io_cpu_response || dma_response || tp0_response ||
                             sram_response || rom_response ||
                             rom_store_response || fault_response)),
                  .fault(fault_response || (tp0_response && tp0_fault)),
                  .load(io_cpu_response ? (uart_response ? uart_data : spi_data)
                        : dma_response  ? dma_data
                        : tp0_response  ? tp0_data
                        : rom_response  ? rom_read_data
                        : sram_response ? sram_data
                                        : 32'b0),
                  .retire_valid(retire_valid),
                  .retire_pc(retire_pc),
                  .halted(halted));
    generate
        if (ENABLE_DMA0 != 0)
        begin : with_dma0
            tx_dma #(.MEMORY_BASE(SRAM0_BASE),
                     .MEMORY_MASK(SRAM0_MASK))
                dma(.clk(clk),
                    .reset(reset),
                    .req_valid(request && dma_selected),
                    .req_write(write),
                    .req_word(address[4 : 2]),
                    .req_mask(mask),
                    .req_data(store_data),
                    .req_ready(dma_ready),
                    .rsp_valid(dma_response),
                    .rsp_data(dma_data),
                    .irq(dma_irq),
                    .read_valid(dma_read),
                    .read_ready(dma_read_ready),
                    .read_address(dma_read_address),
                    .read_rsp_valid(dma_read_response),
                    .read_rsp_data(sram_data),
                    .destination(dma_destination),
                    .destination_valid(ENABLE_SRAM0 != 0 &&
                                       (dma_uart || dma_spi)),
                    .tx_valid(dma_tx),
                    .tx_ready(dma_tx_ready),
                    .tx_data(dma_byte));
            tx_mmio_arbiter #(.FIXED_RESPONSE(1))
                io_arbiter(.clk(clk),
                           .reset(reset),
                           .cpu_valid(request && cpu_io),
                           .dma_valid(dma_tx),
                           .bus_ready(io_ready),
                           .bus_rsp_valid(uart_response || spi_response),
                           .cpu_ready(io_cpu_ready),
                           .dma_ready(dma_tx_ready),
                           .bus_valid(io_valid),
                           .select_dma(io_dma),
                           .cpu_rsp_valid(io_cpu_response));
        end
        else
        begin : without_dma0
            assign io_valid = request && cpu_io;
            assign io_dma = 0;
            assign io_cpu_ready = io_ready;
            assign io_cpu_response = uart_response || spi_response;
            assign dma_ready = 0;
            assign dma_response = 0;
            assign dma_data = 0;
            assign dma_irq = 0;
            assign dma_read = 0;
            assign dma_read_address = 0;
            assign dma_destination = 0;
            assign dma_byte = 0;
        end
        if (ENABLE_SPI0 != 0)
        begin : with_spi0
            spi #(.HALF_PERIOD(SPI0_HALF_PERIOD))
                serial(.clk(clk),
                       .reset(reset),
                       .miso(spi_miso),
                       .mosi(spi_mosi),
                       .sclk(spi_sclk),
                       .cs_n(spi_cs_n),
                       .dc(spi_dc),
                       .req_valid(io_valid && io_spi),
                       .req_write(io_write),
                       .req_word(io_word),
                       .req_mask(io_mask),
                       .req_data(io_data),
                       .req_ready(spi_ready),
                       .rsp_valid(spi_response),
                       .rsp_data(spi_data));
        end
        else
        begin : without_spi0
            assign spi_sclk = 0;
            assign spi_mosi = 0;
            assign spi_cs_n = 1;
            assign spi_dc = 0;
            assign spi_ready = 0;
            assign spi_response = 0;
            assign spi_data = 0;
        end
        if (ENABLE_UART0 != 0)
        begin : with_uart0
            wire [4 : 0] unused_events;
            uart #(.CLKS_PER_BIT(UART0_CLKS_PER_BIT))
                serial(.clk(clk),
                       .reset(reset),
                       .rx(rx),
                       .tx(tx),
                       .rx_available(unused_events[0]),
                       .tx_ready(unused_events[1]),
                       .rx_error(unused_events[2]),
                       .rx_irq(unused_events[3]),
                       .tx_irq(unused_events[4]),
                       .req_valid(io_valid && io_uart),
                       .req_write(io_write),
                       .req_word(io_word[0]),
                       .req_mask(io_mask),
                       .req_data(io_data),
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
        if (ENABLE_TP0 != 0)
        begin : with_tp0
            // Without SRAM, even the smallest colormap cannot fit this window.
            localparam [31 : 0] TP0_SRAM_MASK = ENABLE_SRAM0 != 0
                                                    ? SRAM0_MASK
                                                    : 32'hffffffff;
`ifdef VERILATOR
            assign sim_texel_pixel_busy = sim_texel_busy;
            assign sim_texel_setup_busy = 1'b0;
`endif
            texel_pipeline #(.SRAM_BASE(SRAM0_BASE),
                             .SRAM_MASK(TP0_SRAM_MASK))
                tp0(
`ifdef VERILATOR
                        .sim_busy(sim_texel_busy),
`endif
                        .clk(clk),
                        .reset(reset),
                        .command_valid(1'b0),
                        .command_column(1'b0),
                        .command_dest(32'b0),
                        .command_count(32'b0),
                        .command_pos(32'b0),
                        .command_step(32'b0),
                        .command_source(32'b0),
                        .command_cmap(32'b0),
                        .command_ready(),
                        .command_error(),
                        .command_busy(),
                        .command_queue_level(),
                        .mmio_req_valid(request && texel_selected),
                        .mmio_req_write(write),
                        .mmio_req_addr(address[4 : 0]),
                        .mmio_req_mask(mask),
                        .mmio_req_data(store_data),
                        .mmio_req_ready(tp0_ready),
                        .mmio_req_can_fault(tp0_can_fault),
                        .mmio_rsp_valid(tp0_response),
                        .mmio_rsp_fault(tp0_fault),
                        .mmio_rsp_data(tp0_data),
                        .sram_req_valid(tp0_sram_request),
                        .sram_req_ready(tp0_sram_ready),
                        .sram_req_write(tp0_sram_write),
                        .sram_req_addr(tp0_sram_address),
                        .sram_req_mask(tp0_sram_mask),
                        .sram_req_data(tp0_sram_data),
                        .sram_rsp_valid(tp0_sram_response),
                        .sram_rsp_data(sram_data),
                        .sram_snoop_valid(sram_snoop_valid),
                        .sram_snoop_base(sram_snoop_base),
                        .sram_snoop_mask(sram_snoop_mask));
        end
        else if (ENABLE_TP1 != 0)
        begin : with_tp1
            texel_pipeline_v1 #(.SRAM_BASE(SRAM0_BASE),
                                .SRAM_MASK(ENABLE_SRAM0 != 0 ? SRAM0_MASK
                                                             : 32'hffffffff))
                tp1(
`ifdef VERILATOR
                        .sim_busy(sim_texel_busy),
                        .sim_pixel_busy(sim_texel_pixel_busy),
                        .sim_setup_busy(sim_texel_setup_busy),
`endif
                        .clk(clk),
                        .reset(reset),
                        .mmio_req_valid(request && texel_selected),
                        .mmio_req_write(write),
                        .mmio_req_addr(address[5 : 0]),
                        .mmio_req_mask(mask),
                        .mmio_req_data(store_data),
                        .mmio_req_ready(tp0_ready),
                        .mmio_req_can_fault(tp0_can_fault),
                        .mmio_rsp_valid(tp0_response),
                        .mmio_rsp_fault(tp0_fault),
                        .mmio_rsp_data(tp0_data),
                        .sram_req_valid(tp0_sram_request),
                        .sram_req_ready(tp0_sram_ready),
                        .sram_req_write(tp0_sram_write),
                        .sram_req_addr(tp0_sram_address),
                        .sram_req_mask(tp0_sram_mask),
                        .sram_req_data(tp0_sram_data),
                        .sram_rsp_valid(tp0_sram_response),
                        .sram_rsp_data(sram_data),
                        .sram_snoop_valid(sram_snoop_valid),
                        .sram_snoop_base(sram_snoop_base),
                        .sram_snoop_mask(sram_snoop_mask));
        end
        else
        begin : without_tp0
`ifdef VERILATOR
            assign sim_texel_busy = 1'b0;
            assign sim_texel_pixel_busy = 1'b0;
            assign sim_texel_setup_busy = 1'b0;
`endif
            assign tp0_ready = 1'b0;
            assign tp0_can_fault = 1'b0;
            assign tp0_response = 1'b0;
            assign tp0_fault = 1'b0;
            assign tp0_data = 32'b0;
            assign tp0_sram_request = 1'b0;
            assign tp0_sram_write = 1'b0;
            assign tp0_sram_address = 32'b0;
            assign tp0_sram_mask = 4'b0;
            assign tp0_sram_data = 32'b0;
        end
        if (ENABLE_SRAM0 != 0)
        begin : with_sram0
            localparam WORDS = ((~SRAM0_MASK) >> 2) + 1;
            wire ram_request, ram_write, ram_response;
            wire [31 : 0] ram_address, ram_store_data, ram_read_data;
            wire [3 : 0] ram_mask;
            // Snoop the accepted write at the shared port, regardless of owner.
            assign sram_snoop_valid = ram_request && ram_write;
            assign sram_snoop_base = ram_address[31 : 8];
            assign sram_snoop_mask = ram_mask;
            // Requesters are ordered by priority: CPU, TX DMA, then tp0.
            sram_arbiter #(.REQUESTERS(3))
                arbiter(.clk(clk),
                        .reset(reset),
                        .req_valid({tp0_sram_request, dma_read,
                                    request && sram_selected}),
                        .req_write({tp0_sram_write, 1'b0, write}),
                        .req_addr(
                            {tp0_sram_address, dma_read_address, address}),
                        .req_data({tp0_sram_data, 32'b0, store_data}),
                        .req_mask({tp0_sram_mask, 4'hf, mask}),
                        .req_ready(
                            {tp0_sram_ready, dma_read_ready, sram_ready}),
                        .rsp_valid({tp0_sram_response, dma_read_response,
                                    sram_response}),
                        .rsp_data(sram_data),
                        .ram_req_valid(ram_request),
                        .ram_req_write(ram_write),
                        .ram_req_addr(ram_address),
                        .ram_req_data(ram_store_data),
                        .ram_req_mask(ram_mask),
                        .ram_rsp_valid(ram_response),
                        .ram_rsp_data(ram_read_data));
            sram #(.WORDS(WORDS))
                ram(.clk(clk),
                    .reset(reset),
                    .req_valid(ram_request),
                    .req_write(ram_write),
                    .word_address(ram_address[$clog2(WORDS) + 1 : 2]),
                    .req_mask(ram_mask),
                    .req_data(ram_store_data),
                    .rsp_valid(ram_response),
                    .rsp_data(ram_read_data));
        end
        else
        begin : without_sram0
            assign sram_ready = 1'b0;
            assign sram_response = 1'b0;
            assign dma_read_ready = 1'b0;
            assign dma_read_response = 1'b0;
            assign tp0_sram_ready = 1'b0;
            assign tp0_sram_response = 1'b0;
            assign sram_snoop_valid = 1'b0;
            assign sram_snoop_base = 24'b0;
            assign sram_snoop_mask = 4'b0;
            assign sram_data = 32'b0;
        end
    endgenerate
endmodule
