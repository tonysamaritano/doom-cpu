// Proof.cmake connects these to the actual instance ports after elaboration.
// The game and LCD configurations have independent expected LCD enables.
wire f_boot;
wire [11 : 0] f_word;
wire f_lcd, f_can_fault, f_fetch, f_ddr, f_sram, f_uart, f_perf;
wire f_console, f_irq, f_flash, f_net;
`ifdef CACHED_ETHERNET
wire f_net_valid, f_net_write;
wire [1 : 0] f_net_word;
wire [3 : 0] f_net_mask;
wire [31 : 0] f_net_data;
`else
wire f_net_valid = 0;
`endif
`ifdef CACHED_FLASH
wire f_flash_valid;
wire [21 : 0] f_flash_word;
`else
wire f_flash_valid = 0;
`endif
`ifdef CACHED_POWER
wire f_meter_valid;
wire [3 : 0] f_meter_word;
wire f_power = 1;
`else
wire f_power = 0;
`endif
`ifdef CACHED_SD
wire f_sd_valid, f_sd_write;
wire [1 : 0] f_sd_word;
wire [3 : 0] f_sd_mask;
wire [31 : 0] f_sd_data;
wire f_card = 1;
wire f_sd_response = sd_response;
wire [31 : 0] f_sd_reply = sd_data;
`else
wire f_card = 0, f_sd_valid = 0, f_sd_response = 0;
wire [31 : 0] f_sd_reply = 0;
`endif
wire f_video, f_control, f_panel, f_video_write;
wire [31 : 0] f_video_address, f_video_data;
wire [3 : 0] f_video_mask;
wire [13 : 0] f_scratch_word;

// Check the published byte ranges independently of the generated masks.
// No alignment, mask, direction or request-valid assumptions.
function [13 : 0] f_windows;
    input [31 : 0] a;
    begin
        f_windows[0] = a < 32'h00004000;
        f_windows[1] = a >= 32'h10000000 && a < 32'h10010000;
        f_windows[2] = a >= 32'h10040000 && a < 32'h10080000;
        f_windows[3] = a >= 32'h20000000 && a < 32'h30000000;
        f_windows[4] = a >= 32'h40000000 && a < 32'h40000008;
        f_windows[5] = a >= 32'h40000040 && a < 32'h40000080;
        f_windows[6] = a >= 32'h40000080 && a < 32'h400000a0;
        f_windows[7] = f_lcd && a >= 32'h400000a0 && a < 32'h400000b0;
        f_windows[8] = f_console && a >= 32'h400000c0 && a < 32'h400000e0;
        f_windows[9] = f_console && a >= 32'h400000f0 && a < 32'h400000f4;
        f_windows[10] =
            (f_flash && a >= 32'h30000000 && a < 32'h31000000) ||
            (!f_flash && f_net && a >= 32'h40000100 && a < 32'h40000110);
        f_windows[11] =
            f_flash && f_net && a >= 32'h40000100 && a < 32'h40000110;
        f_windows[12] = f_power && a >= 32'h40000140 && a < 32'h40000180;
        f_windows[13] = f_card && a >= 32'h40000110 && a < 32'h40000120;
    end
endfunction

wire [13 : 0] f_live = f_windows(data_address);
wire [13 : 0] f_held = f_windows(address);
wire [13 : 0] f_pc = f_windows(pc);
wire [13 : 0] f_retire = f_windows(retire_pc);
wire [2 : 0] f_word_index = address[4 : 2];
wire f_timer_ok =
         mask == 15 && (f_word_index == 5 ||
                        (write ? (f_word_index == 2 || f_word_index == 3)
                               : (f_word_index < 2 || f_word_index == 4)));
wire f_timer_request = offered && f_held[8];
wire f_inputs_request = offered && f_held[9];
`ifdef CACHED_CONSOLE
wire f_inputs_valid, f_inputs_write;
wire [3 : 0] f_inputs_mask;
wire [31 : 0] f_inputs_meta, f_inputs_levels;
always @*
begin
    assert (INPUTS_BITS == 9);
    assert (f_inputs_valid == f_inputs_request);
    if (f_inputs_valid)
        assert ({f_inputs_write, f_inputs_mask} == {write, mask});
    if (reset)
        assert (!inputs_response);
end
wire f_rx, f_tx, f_error, f_due;
`ifdef CACHED_STREAM
wire f_mac_irq;
wire [3 : 0] f_sources;
wire [4 : 0] f_enabled;
wire [3 : 0] expected_sources = {f_mac_irq, f_error, f_tx, f_rx};
`else
wire [2 : 0] f_sources;
wire [3 : 0] f_enabled;
wire [2 : 0] expected_sources = {f_error, f_tx, f_rx};
`endif

always @*
begin
    assert (f_sources == expected_sources);
    if (reset)
        assert (!f_irq);
end
wire [31 : 0] f_timer_data;
wire [2 : 0] f_timer_word;
wire [3 : 0] f_timer_mask;
wire f_timer_write;
always @*
    if (f_timer_request && accepted)
    begin
        assert ({f_timer_word, f_timer_mask, f_timer_write} ==
                {f_word_index, mask, write});
        if (write)
            assert (f_timer_data == data);
    end
`endif
wire f_meter = f_held[12] && !write && mask == 15;
wire f_invalid = !(|f_held) || (f_held[12] && !f_meter) ||
                 ((f_held[6] || (f_flash && f_held[10])) && write);
wire f_display = f_held[2] || f_held[5] || f_held[7];
wire f_bad_fetch = fetching && !f_pc[0] && !f_pc[3];
always @*
begin
    assert (WINDOW_COUNT ==
            ((f_console ? 10 : 8) + f_flash + f_net + f_power + f_card));
    assert (f_irq == irq);
    if (!f_console)
        assert (!f_irq && !timer_response && !inputs_response);
    assert (!(f_flash_valid && f_net_valid));
    assert (f_sd_valid == (offered && f_held[13]));
`ifdef CACHED_SD
    if (f_sd_valid)
    begin
        assert (!f_flash_valid && !f_net_valid && accepted == sd_ready);
        assert ({f_sd_word, f_sd_write, f_sd_data, f_sd_mask} ==
                {address[3 : 2], write, data, mask});
    end
    if (sd_response)
        assert (answered && other_response && ready);
`endif
`ifdef CACHED_POWER
    assert (f_meter_valid == (offered && f_meter));
    if (f_meter_valid)
        assert (accepted && f_meter_word == address[5 : 2]);
`endif
    assert (ethernet == (f_net && f_held[f_flash ? 11 : 10]));
    assert (f_net_valid == (offered && f_net && f_held[f_flash ? 11 : 10]));
`ifdef CACHED_ETHERNET
    if (f_net_valid)
    begin
        assert (accepted == eth_ready);
        assert ({f_net_word, f_net_mask, f_net_write, f_net_data} ==
                {address[3 : 2], mask, write, data});
    end
`endif
    if (eth_response)
        assert (answered && other_response && ready);
    assert (flash == (f_flash && f_held[10] && !write));
    assert (f_flash_valid == (offered && f_flash && f_held[10] && !write));
    if (f_flash_valid)
    begin
        assert (accepted == flash_ready);
`ifdef CACHED_FLASH
        assert (f_flash_word == address[23 : 2]);
`endif
    end
    if (flash_response)
        assert (answered && other_response && ready);
    assert (inputs == f_held[9]);
    if (f_inputs_request)
        assert (accepted == !reset);
    if (inputs_response)
        assert (answered && other_response && ready);
    assert (timer == f_held[8]);
    if (f_timer_request)
        assert (accepted == !reset);
    if (timer_response)
        assert (answered && other_response && ready);
    assert (live == f_live && held == f_held && instruction_map == f_pc);
    assert ({early_ddr, live[GRAPHICS_SLOT], early_scratch} == f_live[3 : 1]);
    assert (f_can_fault == !(|f_live[3 : 1]));
    assert (direct_load == (!store && (f_live[1] || (f_live[3] && d_ready))));
    assert (early == (ready && request && !store));
    assert ({control, serial, external_data, graphics, scratch, rom} ==
            f_held[5 : 0]);
    assert (lcd == f_held[7]);
    assert (counters == (f_held[6] && !write));
    assert (invalid == f_invalid);
    assert (display == f_display);
    assert (f_video == (offered && f_display));
    assert (f_control == f_held[5] && f_panel == f_held[7]);
    // TP1 and LCD register permissions are checked in the bridge.
    if (f_video)
        assert ({f_video_address, f_video_write, f_video_mask, f_video_data} ==
                {address, write, mask, data});
    assert (f_uart == (offered && f_held[4]));
    assert (f_perf == (offered && f_held[6] && !write));
    assert (f_sram == (!offered || f_held[1]));
    if (f_sram)
        assert (f_scratch_word ==
                (offered ? address[15 : 2] : data_address[15 : 2]));
    assert (f_ddr == (offered ? f_held[3] : early && f_live[3]));
    assert (literal == (offered && f_held[0]));
    if (offered && f_invalid)
        assert (accepted &&
                !(f_uart || f_ddr || f_video || f_perf || f_flash_valid ||
                  f_net_valid || f_sd_valid || f_sram || literal));
    if (immediate)
        assert (answered);

    assert (code == f_pc[3] && boot_pc == f_pc[0]);
    assert (in_ddr == f_retire[3]);
    assert (f_fetch == (fetching && f_pc[3]));
    assert (take_boot == (fetching && !f_pc[3] && !literal && filling == 0));
    assert (f_boot == (literal || take_boot));
    if (f_boot)
        assert (f_word == (literal ? address[13 : 2] : pc[13 : 2]));

    // A stale target can point at any device. Only a concurrent data
    // transaction may reach that device. The instruction side drains
    // older DDR replies and shares the boot port with literal loads.
    if (f_bad_fetch)
    begin
        assert (!f_fetch && !i_accepted);
        if (!offered)
            assert (!f_uart && !f_video && !f_perf && !f_flash_valid &&
                    !f_net_valid && !f_sd_valid);
        assert (fetch_ready == (!reset && !literal && filling == 0));
    end
end

// Check the live-to-held handoff and registered replies. Arbitrary endpoint
// inputs can include an unrelated DDR reply, which takes priority over ROM.
reg f_past = 0;
always @(posedge clk)
begin
    f_past <= 1;
`ifdef CACHED_CONSOLE
    if (f_past)
    begin
        assert (f_irq ==
                (!reset &&
                 $past(!reset && |(f_enabled & {expected_sources, f_due}))));
        // One clock after the commit reply, only the other enabled
        // levels sampled with that reply may assert the interrupt.
        if ($past(f_past && timer_response) &&
            $past(write && f_word_index == 3 && f_timer_ok, 2))
            assert (f_irq ==
                    (!reset &&
                     $past(|(f_enabled[IRQ_SOURCE_COUNT : 1] & f_sources))));
`ifdef CACHED_POWER
        assert (f_inputs_meta ==
                ($past(reset) ? 0 : $past({METER_SIGNATURE, 7'b0, buttons})));
`else
        assert (f_inputs_meta == ($past(reset) ? 0 : $past({23'b0, buttons})));
`endif
        assert (f_inputs_levels == ($past(reset) ? 0 : $past(f_inputs_meta)));
        assert (inputs_response ==
                (!reset && $past(f_inputs_request && !reset)));
        if (inputs_response)
        begin
            assert (inputs_fault == $past(write || mask != 15));
            if (!inputs_fault)
                assert (inputs_data == $past(f_inputs_levels));
        end
    end
`endif
    if (f_past && !$past(reset))
    begin
        if ($past(ready && request))
        begin
            assert (busy && offered == !$past(direct_load));
            assert ({address, write, mask, data} ==
                    $past({data_address, store, store_mask, store_data}));
        end
        assert (immediate == $past(offered && (f_held[0] || f_held[6] ||
                                               f_meter || f_invalid)));
        assert (response == $past(answered));
        assert (timer_response == (!reset && $past(f_timer_request)));
        if (timer_response)
        begin
            assert (timer_fault == !$past(f_timer_ok));
`ifdef CACHED_CONSOLE
            if ($past(write && f_word_index == 3 && f_timer_ok))
                assert (!f_due);
`endif
        end
        if (response)
        begin
            assert (fault == $past(f_invalid || (gfx_response && gfx_fault) ||
                                   (timer_response && timer_fault) ||
                                   (inputs_response && inputs_fault) ||
                                   (eth_response && eth_fault)));
            if ($past(timer_response && !d_response && !local_response &&
                      !uart_response))
                assert (load == $past(timer_data));
            if ($past(inputs_response && !d_response && !local_response &&
                      !uart_response && !timer_response))
                assert (load == $past(inputs_data));
            // Everted endpoints can reply together. Check the full
            // priority mux, including that collision, without assumptions.
            if ($past((eth_response || f_sd_response || flash_response) &&
                      !d_response && !local_response && !uart_response &&
                      !timer_response && !inputs_response))
                assert (load == $past(eth_response    ? eth_data
                                      : f_sd_response ? f_sd_reply
                                                      : flash_data));
        end
        if ($past(fetch_ready && fetch))
            assert (fetching && pc == $past(fetch_address));
        if ($past(f_bad_fetch && !take_boot))
        begin
            assert (f_bad_fetch && pc == $past(pc));
            if ($past(filling != 0))
                assert (filling == $past(filling - i_response));
        end
        if ($past(take_boot && !f_pc[0]))
            assert (boot_response && !boot_mapped);
        if ($past(boot_response && !boot_mapped && !i_response))
            assert (instruction_valid && instruction == 0);
        // Check the complete path from a granted invalid PC to the
        // illegal instruction. No assumptions about address alignment,
        // decode readiness or the contents of boot memory.
        if ($past(f_past && !i_response) &&
            $past(!reset && f_bad_fetch && !literal && filling == 0, 2))
            assert (instruction_valid && instruction == 0);
    end
end
