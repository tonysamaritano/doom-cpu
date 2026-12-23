// Packaged SoC: every top-level port passes through a bond pad cell. The pad
// list is fixed; the SoC memory map comes from the selected configuration.
module risc_doom_chip
    #(parameter integer ENABLE_UART0 = 0, ENABLE_SRAM0 = 0, ENABLE_ROM0 = 0,
                        ENABLE_TP1 = 0,
      parameter [31 : 0] ROM0_BASE = 0, ROM0_MASK = 0,
      parameter [31 : 0] TP1_BASE = 0, TP1_MASK = 0,
      parameter [31 : 0] UART0_BASE = 0, UART0_MASK = 0,
      parameter [31 : 0] SRAM0_BASE = 0, SRAM0_MASK = 0,
      parameter integer UART0_CLKS_PER_BIT = 16)
    (input wire clk, reset, rx,
     output wire tx, halted,
     output wire [22 : 2] rom_address,
     input wire [31 : 0] rom_data);
    wire core_clk, core_reset, core_rx, core_tx, core_halted;
    wire [31 : 0] core_rom_address, core_rom_data;

    // The ROM pads carry word addresses for a window of at most 8 MiB. Pads
    // above a smaller window stay low for accesses inside it.
    generate
        if (ENABLE_ROM0 == 0 || (~ROM0_MASK) >= 32'h800000)
        begin : unsupported
            unsupported_chip_rom_window invalid();
        end
    endgenerate

    risc_doom_soc #(.ENABLE_UART0(ENABLE_UART0),
                    .ENABLE_SRAM0(ENABLE_SRAM0),
                    .ENABLE_ROM0(ENABLE_ROM0),
                    .ENABLE_TP1(ENABLE_TP1),
                    .TP1_BASE(TP1_BASE),
                    .TP1_MASK(TP1_MASK),
                    .ROM0_BASE(ROM0_BASE),
                    .ROM0_MASK(ROM0_MASK),
                    .UART0_BASE(UART0_BASE),
                    .UART0_MASK(UART0_MASK),
                    .SRAM0_BASE(SRAM0_BASE),
                    .SRAM0_MASK(SRAM0_MASK),
                    .UART0_CLKS_PER_BIT(UART0_CLKS_PER_BIT))
        soc(.clk(core_clk),
            .reset(core_reset),
            .rx(core_rx),
            .spi_miso(1'b0),
            .spi_sclk(),
            .spi_mosi(),
            .spi_cs_n(),
            .spi_dc(),
`ifdef VERILATOR
            // Simulation observers have no package pins.
            .retire_valid(),
            .retire_pc(),
            .sim_texel_busy(),
            .sim_texel_status_poll(),
            .sim_texel_submit_stall(),
            .sim_texel_pixel_busy(),
            .sim_texel_setup_busy(),
            .sim_sram_grants(),
`endif
            .tx(core_tx),
            .halted(core_halted),
            .rom_address(core_rom_address),
            .rom_data(core_rom_data));

    chip_pad_input pad_clk(.pad(clk),
                           .core(core_clk));
    chip_pad_input pad_reset(.pad(reset),
                             .core(core_reset));
    chip_pad_input pad_rx(.pad(rx),
                          .core(core_rx));
    chip_pad_output pad_tx(.core(core_tx),
                           .pad(tx));
    chip_pad_output pad_halted(.core(core_halted),
                               .pad(halted));

    // One named instance per bond pad, so floorplans can order them.
    chip_pad_output pad_rom_address_2(.core(core_rom_address[2]),
                                      .pad(rom_address[2]));
    chip_pad_output pad_rom_address_3(.core(core_rom_address[3]),
                                      .pad(rom_address[3]));
    chip_pad_output pad_rom_address_4(.core(core_rom_address[4]),
                                      .pad(rom_address[4]));
    chip_pad_output pad_rom_address_5(.core(core_rom_address[5]),
                                      .pad(rom_address[5]));
    chip_pad_output pad_rom_address_6(.core(core_rom_address[6]),
                                      .pad(rom_address[6]));
    chip_pad_output pad_rom_address_7(.core(core_rom_address[7]),
                                      .pad(rom_address[7]));
    chip_pad_output pad_rom_address_8(.core(core_rom_address[8]),
                                      .pad(rom_address[8]));
    chip_pad_output pad_rom_address_9(.core(core_rom_address[9]),
                                      .pad(rom_address[9]));
    chip_pad_output pad_rom_address_10(.core(core_rom_address[10]),
                                       .pad(rom_address[10]));
    chip_pad_output pad_rom_address_11(.core(core_rom_address[11]),
                                       .pad(rom_address[11]));
    chip_pad_output pad_rom_address_12(.core(core_rom_address[12]),
                                       .pad(rom_address[12]));
    chip_pad_output pad_rom_address_13(.core(core_rom_address[13]),
                                       .pad(rom_address[13]));
    chip_pad_output pad_rom_address_14(.core(core_rom_address[14]),
                                       .pad(rom_address[14]));
    chip_pad_output pad_rom_address_15(.core(core_rom_address[15]),
                                       .pad(rom_address[15]));
    chip_pad_output pad_rom_address_16(.core(core_rom_address[16]),
                                       .pad(rom_address[16]));
    chip_pad_output pad_rom_address_17(.core(core_rom_address[17]),
                                       .pad(rom_address[17]));
    chip_pad_output pad_rom_address_18(.core(core_rom_address[18]),
                                       .pad(rom_address[18]));
    chip_pad_output pad_rom_address_19(.core(core_rom_address[19]),
                                       .pad(rom_address[19]));
    chip_pad_output pad_rom_address_20(.core(core_rom_address[20]),
                                       .pad(rom_address[20]));
    chip_pad_output pad_rom_address_21(.core(core_rom_address[21]),
                                       .pad(rom_address[21]));
    chip_pad_output pad_rom_address_22(.core(core_rom_address[22]),
                                       .pad(rom_address[22]));
    chip_pad_input pad_rom_data_0(.pad(rom_data[0]),
                                  .core(core_rom_data[0]));
    chip_pad_input pad_rom_data_1(.pad(rom_data[1]),
                                  .core(core_rom_data[1]));
    chip_pad_input pad_rom_data_2(.pad(rom_data[2]),
                                  .core(core_rom_data[2]));
    chip_pad_input pad_rom_data_3(.pad(rom_data[3]),
                                  .core(core_rom_data[3]));
    chip_pad_input pad_rom_data_4(.pad(rom_data[4]),
                                  .core(core_rom_data[4]));
    chip_pad_input pad_rom_data_5(.pad(rom_data[5]),
                                  .core(core_rom_data[5]));
    chip_pad_input pad_rom_data_6(.pad(rom_data[6]),
                                  .core(core_rom_data[6]));
    chip_pad_input pad_rom_data_7(.pad(rom_data[7]),
                                  .core(core_rom_data[7]));
    chip_pad_input pad_rom_data_8(.pad(rom_data[8]),
                                  .core(core_rom_data[8]));
    chip_pad_input pad_rom_data_9(.pad(rom_data[9]),
                                  .core(core_rom_data[9]));
    chip_pad_input pad_rom_data_10(.pad(rom_data[10]),
                                   .core(core_rom_data[10]));
    chip_pad_input pad_rom_data_11(.pad(rom_data[11]),
                                   .core(core_rom_data[11]));
    chip_pad_input pad_rom_data_12(.pad(rom_data[12]),
                                   .core(core_rom_data[12]));
    chip_pad_input pad_rom_data_13(.pad(rom_data[13]),
                                   .core(core_rom_data[13]));
    chip_pad_input pad_rom_data_14(.pad(rom_data[14]),
                                   .core(core_rom_data[14]));
    chip_pad_input pad_rom_data_15(.pad(rom_data[15]),
                                   .core(core_rom_data[15]));
    chip_pad_input pad_rom_data_16(.pad(rom_data[16]),
                                   .core(core_rom_data[16]));
    chip_pad_input pad_rom_data_17(.pad(rom_data[17]),
                                   .core(core_rom_data[17]));
    chip_pad_input pad_rom_data_18(.pad(rom_data[18]),
                                   .core(core_rom_data[18]));
    chip_pad_input pad_rom_data_19(.pad(rom_data[19]),
                                   .core(core_rom_data[19]));
    chip_pad_input pad_rom_data_20(.pad(rom_data[20]),
                                   .core(core_rom_data[20]));
    chip_pad_input pad_rom_data_21(.pad(rom_data[21]),
                                   .core(core_rom_data[21]));
    chip_pad_input pad_rom_data_22(.pad(rom_data[22]),
                                   .core(core_rom_data[22]));
    chip_pad_input pad_rom_data_23(.pad(rom_data[23]),
                                   .core(core_rom_data[23]));
    chip_pad_input pad_rom_data_24(.pad(rom_data[24]),
                                   .core(core_rom_data[24]));
    chip_pad_input pad_rom_data_25(.pad(rom_data[25]),
                                   .core(core_rom_data[25]));
    chip_pad_input pad_rom_data_26(.pad(rom_data[26]),
                                   .core(core_rom_data[26]));
    chip_pad_input pad_rom_data_27(.pad(rom_data[27]),
                                   .core(core_rom_data[27]));
    chip_pad_input pad_rom_data_28(.pad(rom_data[28]),
                                   .core(core_rom_data[28]));
    chip_pad_input pad_rom_data_29(.pad(rom_data[29]),
                                   .core(core_rom_data[29]));
    chip_pad_input pad_rom_data_30(.pad(rom_data[30]),
                                   .core(core_rom_data[30]));
    chip_pad_input pad_rom_data_31(.pad(rom_data[31]),
                                   .core(core_rom_data[31]));
endmodule
