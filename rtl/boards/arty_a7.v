// Digilent Arty A7. Only the clock, reset, USB UART and four LEDs cross
// this boundary. The selected SoC profile owns the firmware memory map.
module arty_a7
    #(parameter integer ENABLE_UART0 = 0, ENABLE_SRAM0 = 0, ENABLE_ROM0 = 0,
      parameter [31 : 0] ROM0_BASE = 0, ROM0_MASK = 0, UART0_BASE = 0,
                         UART0_MASK = 0, SRAM0_BASE = 0, SRAM0_MASK = 0,
      parameter integer ENABLE_TP1 = 0,
      parameter [31 : 0] TP1_BASE = 0, TP1_MASK = 0,
      parameter integer CLOCK_MHZ = 25)
    (input wire clk100, reset_n, rx,
     output wire tx,
     output wire [3 : 0] led);
    // From the 100 MHz oscillator, divide the PLL VCO by 20 for 50..75
    // MHz in 5 MHz steps. Use 1000/40 for 25 MHz and 1300/25 for 52 MHz.
    // This keeps the VCO within the Artix-7 -1 limit of 800..1600 MHz.
    localparam integer PLL_DIVIDE = CLOCK_MHZ == 25   ? 40
                                    : CLOCK_MHZ == 52 ? 25
                                                      : 20;
    localparam integer PLL_MULT = CLOCK_MHZ * PLL_DIVIDE / 100;
    generate
        if ((CLOCK_MHZ != 25 && (CLOCK_MHZ < 50 || CLOCK_MHZ > 75)) ||
            100 * PLL_MULT != CLOCK_MHZ * PLL_DIVIDE)
        begin : invalid_clock
            unsupported_arty_clock invalid();
        end
    endgenerate
    wire clk, locked;
`ifdef VERILATOR
    // Advance a half-cycle on the input at each edge. The same PLL ratio
    // gives the exact mean frequency with edges quantized to 5 ns.
    // Analog lock and clock routing still need a board test.
    integer phase = 0;
    always @(posedge clk100 or negedge clk100)
        phase <= (phase + PLL_MULT) % (2 * PLL_DIVIDE);
    assign clk = phase >= PLL_DIVIDE;
    assign locked = 1'b1;
`else
    wire feedback, pll_clk;
    PLLE2_BASE #(.CLKIN1_PERIOD(10.0),
                 .DIVCLK_DIVIDE(1),
                 .CLKFBOUT_MULT(PLL_MULT),
                 .CLKOUT0_DIVIDE(PLL_DIVIDE))
        pll(.CLKIN1(clk100),
            .CLKFBIN(feedback),
            .CLKFBOUT(feedback),
            .CLKOUT0(pll_clk),
            .LOCKED(locked),
            .RST(1'b0),
            .PWRDWN(1'b0));
    BUFG clock_buffer(.I(pll_clk),
                      .O(clk));
`endif

    // Require a stable release for 2^17 clocks after startup or button bounce.
    (* async_reg = "true" *) reg [1 : 0] run_sync = 0;
    reg [17 : 0] startup = 0;
    wire reset = !startup[17];
    always @(posedge clk)
    begin
        run_sync <= {run_sync[0], locked && reset_n};
        if (!run_sync[1])
            startup <= 0;
        else if (reset)
            startup <= startup + 1'b1;
    end

    // The SoC registers the response. Its shared ROM port presents a byte
    // offset and needs the addressed word on the same edge.
    localparam integer WORDS = ((~ROM0_MASK) >> 2) + 1;
    reg [31 : 0] rom[0 : WORDS - 1];
    initial
        $readmemh("boot.mem", rom);
    wire [31 : 0] offset;
    wire [31 : 0] data = rom[offset[$clog2(WORDS) + 1 : 2]];
    localparam integer BAUD = 115200;
    wire halted, serial_tx;
    risc_doom_soc #(.ENABLE_UART0(ENABLE_UART0),
                    .ENABLE_SRAM0(ENABLE_SRAM0),
                    .ENABLE_TP1(ENABLE_TP1),
                    .TP1_BASE(TP1_BASE),
                    .TP1_MASK(TP1_MASK),
                    .ENABLE_ROM0(ENABLE_ROM0),
                    .ROM0_BASE(ROM0_BASE),
                    .ROM0_MASK(ROM0_MASK),
                    .UART0_BASE(UART0_BASE),
                    .UART0_MASK(UART0_MASK),
                    .SRAM0_BASE(SRAM0_BASE),
                    .SRAM0_MASK(SRAM0_MASK),
                    .UART0_CLKS_PER_BIT((CLOCK_MHZ * 1000000 + BAUD / 2) /
                                        BAUD))
        soc(.clk(clk),
            .reset(reset),
            .rx(rx),
            .tx(serial_tx),
            .spi_miso(1'b0),
            .spi_sclk(),
            .spi_mosi(),
            .spi_cs_n(),
            .spi_dc(),
`ifdef VERILATOR
            .retire_valid(),
            .retire_pc(),
            .sim_texel_busy(),
            .sim_texel_status_poll(),
            .sim_texel_submit_stall(),
            .sim_texel_pixel_busy(),
            .sim_texel_setup_busy(),
            .sim_sram_grants(),
`endif
            .halted(halted),
            .rom_address(offset),
            .rom_data(data));

    reg [23 : 0] heartbeat;
    reg tx_seen;
    always @(posedge clk)
    begin
        if (reset)
        begin
            heartbeat <= 0;
            tx_seen <= 0;
        end
        else
        begin
            heartbeat <= heartbeat + 1'b1;
            if (!serial_tx)
                tx_seen <= 1;
        end
    end
    assign tx = reset || serial_tx;
    assign led = {reset, halted, tx_seen, heartbeat[23]};
endmodule
