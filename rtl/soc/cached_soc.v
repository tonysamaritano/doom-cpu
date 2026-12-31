// Clock domains for the bootable cached system. A single
// ordered data slot prevents MMIO from passing a pending cache refill.
module cached_soc
    #(parameter integer ENABLE_TP1 = 1, ENABLE_LCD = 0, ENABLE_STREAM = 0,
                        ENABLE_TFT = 0, UART0_BAUD = 500000,
      parameter integer INPUTS_BITS = 1, RESET_COPIES = 1,
      parameter integer UART0_RX_DEPTH = 1, UART0_RX_TRIGGER = 1,
                        UART0_TX_DEPTH = 1, UART0_TX_TRIGGER = 0, CLOCK_HZ = 0,
                        I_INDEX_BITS = 10, D_INDEX_BITS = 9,
      parameter [31 : 0] RESET_PC = 0)
    (input wire clk, gfx_clk, gfx_reset, mem_clk, mem_reset, rx, btn0,
     input wire [RESET_COPIES - 1 : 0] reset,
     input wire [INPUTS_BITS - 1 : 0] buttons,
`ifdef CACHED_POWER
     input wire sample_valid,
     input wire [95 : 0] sample_data,
`endif
     input wire eth_rx_clk, eth_rx_dv, eth_rxerr, eth_tx_clk,
     input wire [3 : 0] eth_rxd,
     output wire eth_tx_en,
     output wire [3 : 0] eth_txd,
`ifdef CACHED_SD
     input wire sd_miso,
     output wire sd_cs_n, sd_clk, sd_mosi,
`endif
     input wire flash_miso,
     output wire flash_cs_n, flash_clk, flash_mosi,
     output wire tx, halted, executing,
     output wire [7 : 0] tft_data,
     output wire tft_wr_n,
     output wire lcd_clk, lcd_din,
     output wire lcd_cs_n, lcd_dc, lcd_reset_n, lcd_bl,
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
     output wire sim_draw, sim_load_wait
`endif
    );
    if (CLOCK_HZ <= 0)
    begin : invalid_clock
        clock_hz_must_be_positive invalid();
    end

`ifndef VERILATOR
    wire retire_valid;
    wire [31 : 0] retire_pc;
`endif
`include "cached_windows.vh"
    // A board may replicate the CPU reset to shorten physical wires.
    // Every bit must carry the same registered value on every edge.
    wire local_reset, core_reset, cache_reset, video_reset, io_reset,
         perf_reset;
    if (RESET_COPIES == 1)
        assign {perf_reset,  io_reset,   video_reset,
                cache_reset, core_reset, local_reset} = {6{reset[0]}};
    else if (RESET_COPIES == 6)
        assign {perf_reset,  io_reset,   video_reset,
                cache_reset, core_reset, local_reset} = reset;
    else
    begin : invalid_reset
        unsupported_reset_copies invalid();
    end

    wire irq;
    wire [WINDOW_COUNT - 1 : 0] live, held, instruction_map;
    reg [31 : 0] pc, address;
    wire fetch, fetch_ready;
    wire [31 : 0] fetch_address;
    wire request, store;
    wire [31 : 0] data_address, store_data;
    wire [3 : 0] store_mask;
    reg busy, offered, response, fault;
    reg [31 : 0] load;
    reg instruction_valid;
    reg [31 : 0] instruction;
    // Registered peripheral replies move into the CPU response register
    // on this edge. A new request can reuse the vacated data slot.
    wire answered, other_response, gfx_available;
    // The core suppresses request on reset. Capacity by itself never
    // starts a read or reserves the data slot.
    wire ready = !busy || other_response || gfx_available;
    // A load can start its RAM read from the registered MEM address on the
    // request edge. RAM enables ignore the late request-valid term.
    wire early_scratch = live[SRAM0_SLOT];
    wire early_ddr = live[DDR_SLOT];
    wire early = ready && request && !store;
    wire d_ready;
    wire direct_load = !store && (early_scratch || (early_ddr && d_ready));
`ifdef VERILATOR
    assign sim_load_wait = early && early_ddr && !d_ready;
`endif

    // This ROM has no exception handler. Its first unmapped word reads
    // as an illegal instruction, making a trap halt instead of entering
    // the middle of the loader with the guest's stack and registers.
    risc_doom_system #(.RESET_PC(RESET_PC),
                       .RESET_TRAP_VECTOR(ROM0_BASE + ~ROM0_MASK + 1'b1),
                       .SLOTS(WINDOW_COUNT),
                       .BASES(WINDOW_BASES),
                       .MASKS(WINDOW_MASKS),
                       .ENABLED(WINDOW_ENABLES),
                       .NO_FAULT(WINDOW_POLICY))
        processor(.clk(clk),
                  .reset(core_reset),
                  .irq(irq),
                  .pc(pc),
                  .held_address(address),
                  .code(instruction_map),
                  .live(live),
                  .held(held),
                  .permitted({WINDOW_COUNT{1'b0}}),
                  .fetch(fetch),
                  .fetch_ready(fetch_ready),
                  .fetch_address(fetch_address),
                  .instruction_valid(instruction_valid),
                  .instruction(instruction),
                  .request(request),
                  .store(store),
                  .data_address(data_address),
                  .store_mask(store_mask),
                  .store_data(store_data),
                  .ready(ready),
                  .response(response),
                  .fault(fault),
                  .load(load),
                  .retire_valid(retire_valid),
                  .retire_pc(retire_pc),
                  .halted(halted));

    reg fetching;
    // Cover the entire fetch window, including stale DDR replies that
    // must drain before handing the instruction port back to the ROM.
    localparam integer FILL_BITS = $clog2(`RISC_DOOM_UARCH_FETCH_DEPTH + 1);
    reg [FILL_BITS - 1 : 0] filling;
    reg write;
    reg [31 : 0] data;
    reg [3 : 0] mask;
    wire code = instruction_map[DDR_SLOT];
    wire external_data = held[DDR_SLOT];
    wire rom = held[ROM0_SLOT];
    wire boot_pc = instruction_map[ROM0_SLOT];
    wire scratch = held[SRAM0_SLOT];
    wire graphics = held[GRAPHICS_SLOT];
    wire control = held[TP1_SLOT];
    wire lcd = held[LCD_SLOT];
    wire display = graphics || control || lcd;
    wire serial = held[UART0_SLOT];
    wire counters = held[PERF_SLOT] && !write;
    wire timer, timer_response, timer_fault, timer_ready;
    wire [31 : 0] timer_data;
    wire inputs, inputs_response, inputs_fault, inputs_ready;
    wire [31 : 0] inputs_data;
    // Keep the meter out of the stock RTL entirely. Even constant-zero
    // selects here change ABC9 mapping in the timing-critical CPU path.
`ifdef CACHED_POWER
    wire meter;
    wire [31 : 0] meter_data;
    wire [31 : 0] levels = {{(32 - INPUTS_BITS){1'b0}}, buttons};
`include "meter_id.vh"
    wire [31 : 0] input_word = {METER_SIGNATURE, levels[15 : 0]};
    assign meter = held[METER_SLOT] && !write && mask == 4'hf;
    power_meter #(.CLOCK_HZ(CLOCK_HZ))
        meter_device(.clk(clk),
                     .reset(local_reset),
                     .valid(sample_valid),
                     .sample(sample_data),
                     .read(offered && meter),
                     .word(address[5 : 2]),
                     .data(meter_data));
`endif
    wire unused_rx_available, unused_tx_ready;
    wire dma_put, dma_commit, dma_space, mac_rx_irq;
    wire [8 : 0] dma_address;
    wire [31 : 0] dma_data;
    wire [10 : 0] dma_length;
    wire uart_rx_irq, uart_tx_irq, uart_rx_error;
    generate
        if (IRQ_TIMER_SLOT >= 0)
        begin : with_console
            wire [IRQ_SOURCE_COUNT : 1] sources;
            if (IRQ_ETHERNET_RX_BIT >= 0)
            begin : rx_source
                assign sources[IRQ_ETHERNET_RX_BIT] = mac_rx_irq;
            end
            assign sources[IRQ_UART_RX_BIT] = uart_rx_irq;
            assign sources[IRQ_UART_TX_BIT] = uart_tx_irq;
            assign sources[IRQ_UART_ERROR_BIT] = uart_rx_error;
            assign timer = held[IRQ_TIMER_SLOT];
            irq_timer #(.SOURCE_COUNT(IRQ_SOURCE_COUNT))
                interrupts(.clk(clk),
                           .reset(io_reset),
                           .sources(sources),
                           .irq(irq),
                           .req_valid(offered && timer),
                           .req_write(write),
                           .req_word(address[4 : 2]),
                           .req_mask(mask),
                           .req_data(data),
                           .req_ready(timer_ready),
                           .rsp_valid(timer_response),
                           .rsp_fault(timer_fault),
                           .rsp_data(timer_data));
        end
        else
        begin : no_console
            assign irq = 0;
            assign timer = 0;
            assign timer_ready = 1;
            assign timer_response = 0;
            assign timer_fault = 0;
            assign timer_data = 0;
        end
        if (INPUTS_SLOT >= 0)
        begin : with_inputs
            assign inputs = held[INPUTS_SLOT];
            input_levels controls(.clk(clk),
                                  .reset(local_reset),
`ifdef CACHED_POWER
                                  .pins(input_word),
`else
                                  .pins({{(32 - INPUTS_BITS){1'b0}}, buttons}),
`endif
                                  .req_valid(offered && inputs),
                                  .req_write(write),
                                  .req_mask(mask),
                                  .req_ready(inputs_ready),
                                  .rsp_valid(inputs_response),
                                  .rsp_fault(inputs_fault),
                                  .rsp_data(inputs_data));
        end
        else
        begin : no_inputs
            assign inputs = 0;
            assign inputs_ready = 1;
            assign inputs_response = 0;
            assign inputs_fault = 0;
            assign inputs_data = 0;
            wire unused_buttons = |buttons;
        end
    endgenerate
    wire flash, flash_response, flash_ready;
    wire [31 : 0] flash_data;
    generate
        if (FLASH_SLOT >= 0)
        begin : with_flash
            // Stores fault locally. Speculative instruction fetches never
            // select NOR.
            assign flash = held[FLASH_SLOT] && !write;
            flash_reader reader(.clk(clk),
                                .reset(local_reset),
                                .req_valid(offered && flash),
                                .req_word(address[23 : 2]),
                                .req_ready(flash_ready),
                                .rsp_valid(flash_response),
                                .rsp_data(flash_data),
                                .cs_n(flash_cs_n),
                                .sclk(flash_clk),
                                .mosi(flash_mosi),
                                .miso(flash_miso));
        end
        else
        begin : no_flash
            assign flash = 0;
            assign flash_ready = 1;
            assign flash_response = 0;
            assign flash_data = 0;
            wire unused_miso = flash_miso;
            assign {flash_cs_n, flash_clk, flash_mosi} = 3'b100;
        end
    endgenerate
`ifdef CACHED_SD
    // Omit even tied-off terms in all other builds. They change ABC9
    // mapping and invalidate the timing of previously routed boards.
    wire sd, sd_response, sd_ready;
    wire [31 : 0] sd_data;
    generate
        if (SD_SLOT >= 0)
        begin : with_sd
            assign sd = held[SD_SLOT];
            sd_spi socket(.clk(clk),
                          .reset(local_reset),
                          .req_valid(offered && sd),
                          .req_write(write),
                          .req_word(address[3 : 2]),
                          .req_mask(mask),
                          .req_data(data),
                          .req_ready(sd_ready),
                          .rsp_valid(sd_response),
                          .rsp_data(sd_data),
                          .cs_n(sd_cs_n),
                          .sclk(sd_clk),
                          .mosi(sd_mosi),
                          .miso(sd_miso));
        end
    endgenerate
`endif
    wire ethernet, eth_response, eth_fault, eth_ready;
    wire [31 : 0] eth_data;
    generate
        if (ETHERNET_SLOT >= 0)
        begin : with_net
            assign ethernet = held[ETHERNET_SLOT];
            mii_mac #(.ENABLE_DMA(ENABLE_STREAM))
                mac(.clk(clk),
                    .rx_irq(mac_rx_irq),
                    .dma_put(dma_put),
                    .dma_commit(dma_commit),
                    .dma_address(dma_address),
                    .dma_data(dma_data),
                    .dma_length(dma_length),
                    .dma_space(dma_space),
                    .reset(io_reset),
                    .req_valid(offered && ethernet),
                    .req_write(write),
                    .req_word(address[3 : 2]),
                    .req_mask(mask),
                    .req_data(data),
                    .req_ready(eth_ready),
                    .rsp_valid(eth_response),
                    .rsp_fault(eth_fault),
                    .rsp_data(eth_data),
                    .rx_clk(eth_rx_clk),
                    .rx_dv(eth_rx_dv),
                    .rx_er(eth_rxerr),
                    .rxd(eth_rxd),
                    .tx_clk(eth_tx_clk),
                    .tx_en(eth_tx_en),
                    .txd(eth_txd));
        end
        else
        begin : no_net
            assign ethernet = 0;
            assign eth_response = 0;
            assign eth_fault = 0;
            assign eth_ready = 1;
            assign eth_data = 0;
            wire unused_mii = |{io_reset,    eth_rx_clk, eth_tx_clk, eth_rx_dv,
                                eth_rxerr,   eth_rxd,    dma_put,    dma_commit,
                                dma_address, dma_data,   dma_length};
            assign {eth_tx_en, eth_txd, mac_rx_irq, dma_space} = 0;
        end
    endgenerate
    wire invalid = !(external_data || rom || scratch || display || serial ||
                     counters || timer || inputs || flash ||
`ifdef CACHED_SD
                     sd ||
`endif
                     ethernet
`ifdef CACHED_POWER
                     || meter
`endif
         );
    wire i_ready, i_response, d_response, i_miss, d_miss;
    wire [31 : 0] i_data, d_data;
    wire i_accepted = fetching && code && i_ready;
    wire d_early = early && early_ddr && d_ready;
    wire d_accepted = (offered && external_data && d_ready) || d_early;
    line_cache #(.I_INDEX_BITS(I_INDEX_BITS),
                 .D_INDEX_BITS(D_INDEX_BITS))
        cache(.clk(clk),
              .reset(cache_reset),
              .mem_clk(mem_clk),
              .mem_reset(mem_reset),
              .i_valid(fetching && code),
              .i_addr(pc),
              .i_ready(i_ready),
              .i_rsp_valid(i_response),
              .i_rsp_data(i_data),
              .d_valid(offered ? external_data : early && early_ddr),
              .d_ready(d_ready),
              .d_write(offered && write),
              .d_addr(offered ? address : data_address),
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
    wire [31 : 0] boot_word;
    reg boot_response, boot_mapped;
    wire literal = offered && rom;
    wire boot_ready = !literal && filling == 0;
    wire take_boot = fetching && !code && boot_ready;
    cached_boot_rom boot_rom(.clk(clk),
                             .read(literal || take_boot),
                             .address(literal ? address[13 : 2] : pc[13 : 2]),
                             .data(boot_word));
    assign fetch_ready =
               !local_reset && (!fetching || (code ? i_ready : boot_ready));
    always @(posedge clk)
    begin
        if (local_reset)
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
            boot_mapped <= boot_pc;
            instruction_valid <= boot_response || i_response;
            instruction <= i_response ? i_data : boot_mapped ? boot_word : 0;
        end
    end

    wire local_response, uart_response, uart_ready;
    wire gfx_ready, gfx_response, gfx_fault;
    wire [31 : 0] local_data, uart_data, gfx_data, perf_data;
    // Scratch can read speculatively, but only an accepted access owns
    // its reply. Writes always come from the registered offer.
    reg early_response;
    wire unused_scratch_response;
    always @(posedge clk)
        early_response <=
            !local_reset && ((early && early_scratch) || (offered && scratch));
    assign local_response = early_response;
    localparam integer SCRATCH_WORDS = ((~SRAM0_MASK) >> 2) + 1;
    localparam integer SCRATCH_MSB = $clog2(SCRATCH_WORDS) + 1;
    sram #(.WORDS(SCRATCH_WORDS))
        scratchpad(.clk(clk),
                   .reset(local_reset),
                   .req_valid(!offered || scratch),
                   .req_write(offered && write),
                   .word_address(offered ? address[SCRATCH_MSB : 2]
                                         : data_address[SCRATCH_MSB : 2]),
                   .req_mask(offered ? mask : 4'hf),
                   .req_data(data),
                   .rsp_valid(unused_scratch_response),
                   .rsp_data(local_data));
    localparam integer UART_DIVIDE =
                           UART0_BAUD > 0
                               ? (CLOCK_HZ + UART0_BAUD / 2) / UART0_BAUD
                               : 0;
    generate
        if (UART_DIVIDE < 4)
        begin : invalid_baud
            unsupported_uart_rate invalid();
        end
    endgenerate
    uart #(.CLKS_PER_BIT(UART_DIVIDE),
           .RX_DEPTH(UART0_RX_DEPTH),
           .RX_TRIGGER(UART0_RX_TRIGGER),
           .TX_DEPTH(UART0_TX_DEPTH),
           .TX_TRIGGER(UART0_TX_TRIGGER))
        console(.clk(clk),
                .reset(local_reset),
                .rx(rx),
                .tx(tx),
                .rx_available(unused_rx_available),
                .rx_irq(uart_rx_irq),
                .tx_ready(unused_tx_ready),
                .tx_irq(uart_tx_irq),
                .rx_error(uart_rx_error),
                .req_valid(offered && serial),
                .req_write(write),
                .req_word(address[2]),
                .req_mask(mask),
                .req_data(data),
                .req_ready(uart_ready),
                .rsp_valid(uart_response),
                .rsp_data(uart_data));
    cached_graphics #(.ENABLE_TP1(ENABLE_TP1),
                      .ENABLE_LCD(ENABLE_LCD),
                      .ENABLE_STREAM(ENABLE_STREAM),
                      .ENABLE_TFT(ENABLE_TFT),
                      .CLOCK_HZ(CLOCK_HZ),
                      .GRAPHICS_BASE(GRAPHICS_BASE),
                      .GRAPHICS_MASK(GRAPHICS_MASK))
        video(.clk(clk),
              .reset(video_reset),
              .btn0(btn0),
              .gfx_clk(gfx_clk),
              .gfx_reset(gfx_reset),
              .req_valid(offered && display),
              .req_control(control),
              .req_lcd(lcd),
              .dma_put(dma_put),
              .dma_commit(dma_commit),
              .dma_address(dma_address),
              .dma_data(dma_data),
              .dma_length(dma_length),
              .dma_space(dma_space),

              .tft_data(tft_data),
              .tft_wr_n(tft_wr_n),
              .lcd_clk(lcd_clk),
              .lcd_din(lcd_din),
              .lcd_cs_n(lcd_cs_n),
              .lcd_dc(lcd_dc),
              .lcd_reset_n(lcd_reset_n),
              .lcd_bl(lcd_bl),
              .req_ready(gfx_ready),
              .req_write(write),
              .req_addr(address),
              .req_mask(mask),
              .req_data(data),
              .rsp_valid(gfx_response),
              .rsp_available(gfx_available),
              .rsp_fault(gfx_fault),
`ifdef VERILATOR
              .sim_draw(sim_draw),
`endif
              .rsp_data(gfx_data));

    reg d_wait, started;
    wire in_ddr = (retire_pc & DDR_MASK) == DDR_BASE;
    assign executing = started;
    always @(posedge clk)
    begin
        if (local_reset)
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
    perf_counters perf(.clk(clk),
                       .reset(perf_reset),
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
                    : timer       ? timer_ready
                    : inputs      ? inputs_ready
                    : ethernet    ? eth_ready
`ifdef CACHED_SD
                    : sd ? sd_ready
`endif
                    : flash   ? flash_ready
                    : display ? gfx_ready
                              : 1'b1;
    assign other_response = d_response || local_response || uart_response ||
                            timer_response || inputs_response ||
                            flash_response ||
`ifdef CACHED_SD
                            sd_response ||
`endif
                            eth_response || immediate;
    assign answered = other_response || gfx_response;
    always @(posedge clk)
    begin
        if (local_reset)
        begin
            busy <= 0;
            offered <= 0;
            response <= 0;
            immediate <= 0;
            fault <= 0;
        end
        else
        begin
            if (offered && accepted)
                offered <= 0;
`ifdef CACHED_POWER
            immediate <= literal || (offered && (counters || meter || invalid));
`else
            immediate <= literal || (offered && (counters || invalid));
`endif
            response <= answered;
            if (answered)
            begin
                busy <= 0;
                fault <= invalid || (gfx_response && gfx_fault) ||
                         (timer_response && timer_fault) ||
                         (inputs_response && inputs_fault) ||
                         (eth_response && eth_fault);
                load <= d_response        ? d_data
                        : local_response  ? local_data
                        : uart_response   ? uart_data
                        : timer_response  ? timer_data
                        : inputs_response ? inputs_data
                        : eth_response    ? eth_data
`ifdef CACHED_SD
                        : sd_response ? sd_data
`endif
                        : flash_response ? flash_data
                        : gfx_response   ? gfx_data
`ifdef CACHED_POWER
                        : meter ? meter_data
`endif
                        : counters ? perf_data
                                   : boot_word;
            end
            if (ready && request)
            begin
                // A busy D bank needs a registered retry. Replacing the
                // slot here takes priority over clearing its old owner.
                busy <= 1;
                offered <= !direct_load;
                {address, write, mask, data} <=
                    {data_address, store, store_mask, store_data};
            end
        end
    end
endmodule
