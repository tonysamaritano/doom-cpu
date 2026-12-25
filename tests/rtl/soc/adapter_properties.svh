// Proof.cmake exposes the core pins as the proof boundary. All addresses,
// directions, lane masks and store data are symbolic. Only the master must
// hold an aligned request until acceptance or reset.
wire f_ready, f_returned, f_fault, f_can_fault;
wire f_locked, f_held_dma;
wire f_take = request && f_ready;
wire [68 : 0] f_payload = {write, mask, address, store_data};
reg f_stalled;
reg [68 : 0] f_saved;
always @(posedge clk)
begin
    f_stalled <= !reset && request && !f_ready;
    f_saved <= f_payload;
end
(* keep *)
    wire f_legal = reset || ((!request || address[1 : 0] == 0) &&
                             (!f_stalled || (request && f_payload == f_saved)));

// Check the expected endpoint by range independently of the masked decode.
function f_hit;
    input enabled;
    input [31 : 0] addr, base, addr_mask;
    begin
        f_hit = enabled && addr >= base && addr <= (base | ~addr_mask);
    end
endfunction
wire f_rom = f_hit(ENABLE_ROM0, address, ROM0_BASE, ROM0_MASK);
wire f_ram = f_hit(ENABLE_SRAM0, address, SRAM0_BASE, SRAM0_MASK);
wire f_uart = f_hit(ENABLE_UART0, address, UART0_BASE, UART0_MASK);
wire f_spi = f_hit(ENABLE_SPI0, address, SPI0_BASE, SPI0_MASK);
wire f_dma = f_hit(ENABLE_DMA0, address, DMA0_BASE, DMA0_MASK);
wire f_tp = f_hit(ENABLE_TP0, address, TP0_BASE, TP0_MASK) ||
            f_hit(ENABLE_TP1, address, TP1_BASE, TP1_MASK);
wire f_unmapped = !(f_rom || f_ram || f_uart || f_spi || f_dma || f_tp);
wire [7 : 0] f_selected = {f_unmapped, f_tp,  f_dma,          f_spi,
                           f_uart,     f_ram, f_rom && write, f_rom && !write};
wire [7 : 0] f_replies = {fault_response,
                          tp0_response,
                          dma_response,
                          io_cpu_response && spi_response,
                          io_cpu_response && uart_response,
                          sram_response,
                          rom_store_response,
                          rom_response};

reg [7 : 0] f_owed;
reg f_promised, f_expect_fault;
always @(posedge clk)
begin
    f_owed <= f_take ? f_selected : 0;
    f_promised <= f_take && !f_can_fault;
    f_expect_fault <= f_take && (f_unmapped || (f_tp && tp0_can_fault));
end

// A locked CPU grant must still have its stalled I/O offer. This is an
// inductive invariant of the arbiter, never an assumption about the slave.
wire f_bad_grant = f_locked && !f_held_dma && !(f_stalled && cpu_io);
wire f_bad_source = f_replies != f_owed || |(f_replies & (f_replies - 1'b1));
wire f_bad_response =
         f_returned != (|f_owed) || (f_returned && f_fault != f_expect_fault);
wire f_broken_promise = f_promised && f_fault;
(* keep *) wire f_bad = reset ? (f_take || f_returned)
                              : (f_bad_grant || f_bad_source ||
                                 f_bad_response || f_broken_promise);
