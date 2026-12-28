// Both sides sample a shared cold reset before either can leave it. This
// is the async_fifo contract. Either clock can stop, or both can rise at
// the same instant. The board reset sequence has its own skew regression.
// The SoC selects at most one register file. There is no response-ready
// signal. Every CPU response is consumed on its rising edge.
//
// Progress follows from the inductive ranks, conditional on no further
// reset, running clocks, eventual FIFO visibility, TP1 acceptance of a
// held offer, LCD capture completion and eventual palette readiness.
// Each take decreases f_older, irrespective of later pushes. At rank
// zero the exact watched command must be taken next. The graphics
// slot cannot wait on a read ahead of it because a read is always last.
// A taken read either gets its one-cycle reply or waits for capture.
// Its completion then stays stable through two CPU samples and the
// palette wait. No finite bound on stalls or relative clocks is assumed.
reg f_started = 0, f_prev_reset = 1, f_prev_gfx = 1;
reg f_cpu_clear = 0, f_gfx_clear = 0;
wire f_resetting = reset && gfx_reset;
always @($global_clock)
begin
    f_started <= 1;
    f_prev_reset <= reset;
    f_prev_gfx <= gfx_reset;
end
always @(posedge clk)
    f_cpu_clear <= reset;
always @(posedge gfx_clk)
    f_gfx_clear <= gfx_reset;
always @*
begin
    if (!f_started || (reset && !f_prev_reset) || (gfx_reset && !f_prev_gfx))
        assume (f_resetting);
    if (!f_resetting && f_prev_reset && f_prev_gfx)
        assume (f_cpu_clear && f_gfx_clear);
    if (req_valid)
        assume (!(req_lcd && req_control));
end

// Observe the actual instance pins after flattening, including the payload
// that leaves the CPU and the non-posted token tracked inside the FIFO.
wire f_wr_valid, f_rd_ready, f_waiting, f_tp_valid, f_tp_fault;
wire [70 : 0] f_wr_data, f_barrier, f_saved;
wire [4 : 0] f_depth, f_pushes, f_pops, f_tag;
wire f_read_in, f_read_out;
wire [42 : 0] f_tp_payload;
wire f_ram_valid;
wire [52 : 0] f_ram_payload;
wire f_configure, f_palette, f_present, f_launch, f_capture, f_busy;
wire [23 : 0] f_lcd_data;
wire f_push = f_wr_valid && space;

// Independent permissions. TP1 exposes fifteen aligned words up to and
// including CONTROL. Only STATUS is readable. LCD register 2 is PRESENT.
wire f_tp_ok = ENABLE_TP1 != 0 && req_mask == 15 && req_addr[1 : 0] == 0 &&
               req_addr[5 : 2] != 15 && (req_write || req_addr[5 : 2] == 7);
`ifdef CACHED_STREAM
wire f_video, f_panel, f_panel_busy, f_saved_mode, f_saved_network;
reg f_panel_only, f_network_only;
localparam F_PANEL_CAPABLE = 1'b1;
wire f_lcd_ok =
         ENABLE_LCD != 0 && req_mask == 15 &&
         (req_write ? (req_addr[3 : 2] == 0 && req_data < 4194304 && idle) ||
                          (req_addr[3 : 2] == 1 && req_data < 16777216) ||
                          (req_addr[3 : 2] == 2 && req_data <= 1)
                    : req_addr[3 : 2] != 1);
`else
localparam F_PANEL_CAPABLE = 1'b0;
wire f_lcd_ok = ENABLE_LCD != 0 && req_mask == 15 &&
                (req_write ? (req_addr[3 : 2] == 0 && req_data < 12) ||
                                 (req_addr[3 : 2] == 1 && req_data < 16777216)
                           : req_addr[3 : 2] != 1);
`endif
wire f_fault = (req_control && !f_tp_ok) || (req_lcd && !f_lcd_ok);
wire f_snapshot = req_lcd && req_addr[3 : 2] == 2 && f_lcd_ok;
wire f_local = req_lcd && !f_snapshot;
wire f_accept = req_valid && req_ready;
wire f_queue = f_accept && !f_fault && !f_local;
wire f_remote_read = f_queue && (!req_write || f_snapshot);
wire f_local_write = f_accept && f_local && req_write && !f_fault;

`ifdef CACHED_STREAM
always @(posedge clk)
    if (reset)
    begin
        f_panel_only <= 0;
        f_network_only <= 0;
    end
    else
    begin
        if (f_accept && f_snapshot)
            f_panel_only <= req_write && req_data == 1;
        if (f_local_write && req_addr[3 : 2] == 0 && req_data[21 : 16] == 28)
            f_network_only <= req_data[0];
    end
`endif

// Even a blocked PRESENT, a status poll or a rejected write must leave
// a qualified press pending until the CPU actually writes CONFIG.
reg f_keep_replay = 0;
always @(posedge clk)
    f_keep_replay <=
        !reset && replay && !(f_local_write && req_addr[3 : 2] == 0);

// Graphics owns a command until the addressed endpoint takes its write
// or returns its read. Only a consumed write may be replaced on that edge.
localparam F_EMPTY = 0, F_OFFER = 1, F_WAIT = 2;
reg [1 : 0] f_phase;
reg [70 : 0] f_word;
wire f_offer = f_phase == F_OFFER;
wire f_reading = f_phase == F_WAIT;
wire f_copy = f_word[70];
wire f_control = f_word[69];
wire f_write = f_word[68];
wire f_take = f_offer && (f_copy || (f_control ? io_ready : cpu_ready));
wire f_pop = valid && (f_phase == F_EMPTY || (f_take && f_write));
wire f_done = f_reading && (!f_copy || captured);
reg f_toggle;
reg [32 : 0] f_value;
reg [4 : 0] f_taken;
always @(posedge gfx_clk)
    if (gfx_reset)
    begin
        f_phase <= F_EMPTY;
        f_taken <= 0;
        f_toggle <= 0;
    end
    else
    begin
        if (f_take)
        begin
            f_taken <= f_taken + 1'b1;
            f_phase <= f_write ? F_EMPTY : F_WAIT;
        end
        if (f_pop)
        begin
            f_word <= command;
            f_phase <= F_OFFER;
        end
        if (f_done)
        begin
            f_phase <= F_EMPTY;
            f_toggle <= !f_toggle;
            f_value <= f_copy ? 0 : {1'b0, f_control ? io_data : memory_data};
        end
    end

// Count requests on acceptance, remove them only at the selected endpoint.
// A queued read gets a single completion epoch and blocks the next request
// through both synchronizer samples and any palette stall.
reg [4 : 0] f_issued;
reg [70 : 0] f_selected;
wire [70 : 0] f_input = {f_snapshot, req_control, req_write && !f_snapshot,
                         req_addr,   req_mask,    req_data};
reg f_open, f_posted, f_epoch, f_meta, f_sample, f_return;
reg [1 : 0] f_kind;
reg [32 : 0] f_expected;
wire f_arrived = f_open && f_sample != f_epoch && palette_ready;
wire [31 : 0] f_local_data = req_addr[3 : 2] == 0
                                 ? {29'b0, F_PANEL_CAPABLE, replay, idle}
                                 : frames;
always @(posedge clk)
    if (reset)
    begin
        f_issued <= 0;
        f_open <= 0;
        f_epoch <= 0;
        f_meta <= 0;
        f_sample <= 0;
        f_return <= 0;
    end
    else
    begin
        f_meta <= f_toggle;
        f_sample <= f_meta;
        // A posted capture acknowledges once, on queue admission. Its
        // later reply releases the barrier without a second response.
        f_return <= (f_arrived && !f_posted) ||
                    (f_accept && (!f_remote_read || req_write));
        if (f_queue && f_issued == f_tag)
            f_selected <= f_input;
        if (f_queue)
            f_issued <= f_issued + 1'b1;
        if (f_remote_read)
        begin
            f_open <= 1;
            f_posted <= req_write;
            f_kind <= {f_snapshot, req_control};
        end
        if (f_arrived)
        begin
            f_epoch <= !f_epoch;
            f_open <= 0;
            f_expected <= f_value;
        end
        else if (f_accept)
            f_expected <= {f_fault, f_local ? f_local_data : 32'b0};
    end

// A tag includes the wrap bit. At most seventeen commands await
// acceptance, so a live ordinal cannot be reused before its own take.
wire [4 : 0] f_older = f_tag - f_taken;
wire f_inside = (f_tag - f_pops) < f_depth;
wire f_tracked = f_older < (f_issued - f_taken);
wire f_at_gfx = f_phase != F_EMPTY && !f_write;
wire f_in_sync = f_toggle != f_epoch;
always @*
begin
    if (reset)
        assert (!req_ready && !rsp_valid && !f_push);
    if (gfx_reset)
        assert (!valid && !ram_valid && !f_ram_valid && !io_ready);
    // Both capture flags must already be clear if reset is released
    // while the CPU clock is stopped.
    if (f_cpu_clear)
        assert (!replay && !pending && !posted && !presenting && !returning &&
                !observed && reply_sync == 0 && !f_open && !f_return &&
                !f_epoch && !f_sample && !f_meta && f_issued == 0 &&
                f_pushes == 0 && !f_read_in);
    if (f_keep_replay)
        assert (replay);
    if (ENABLE_LCD != 0)
        if (f_gfx_clear)
            assert (!f_busy);
    if (f_gfx_clear)
        assert (!active && !reading && !completed && f_phase == F_EMPTY &&
                !f_toggle && f_taken == 0 && f_pops == 0 && !f_read_out);

    if (!f_resetting)
    begin
        if (reset)
            assert (f_cpu_clear);
        if (gfx_reset)
            assert (f_gfx_clear);

        assert (f_depth <= 16);
        assert (f_issued - f_taken == f_depth + f_offer);
        assert (f_issued == f_pushes && f_pops == f_taken + f_offer);
        if (f_tracked)
        begin
            assert (f_older <= 16 && f_tag != f_issued);
            if (f_older == 0 && f_offer)
                assert (f_word == f_selected);
            else
                assert (f_inside);
        end
        if (f_inside)
        begin
            assert (f_saved == f_selected);
            if (f_waiting && f_tag == f_issued - 1'b1)
                assert (f_saved == f_barrier);
            else
            begin
                assert (!f_saved[70] && f_saved[68]);
                if (f_saved[69])
                    assert (f_saved[37 : 36] == 0 &&
                            f_saved[41 : 36] <= 6'h38 &&
                            f_saved[35 : 32] == 4'hf);
            end
        end
        assert (f_open == (f_waiting || f_at_gfx || f_in_sync));
        assert (!(f_waiting && f_at_gfx));
        assert (!(f_in_sync && (f_waiting || f_at_gfx)));
        if (f_open)
            assert (f_kind != 3);
        if (f_reading)
            assert (!f_write);
        if (f_waiting)
        begin
            assert (f_depth != 0 && !f_push);
            assert (f_barrier[70 : 68] == {f_kind, 1'b0});
            if (f_barrier[69])
                assert (f_barrier[41 : 32] == {6'h1c, 4'hf});
        end
        if (f_at_gfx || f_in_sync)
            assert (f_depth == 0);
        if (f_at_gfx)
            assert (f_word[70 : 69] == f_kind);
        if (f_in_sync)
            assert (reply == f_value && f_phase == F_EMPTY);
        else
            assert (f_sample == f_epoch && f_meta == f_epoch);
        if (f_sample != f_epoch)
            assert (f_meta == f_toggle);

        assert (pending == f_open && observed == f_epoch);
`ifndef CACHED_STREAM
        assert (!posted);
`endif
        assert (reply_sync == {f_sample, f_meta});
        if (f_open)
        begin
            assert (presenting == f_kind[1] && posted == f_posted);
            if (f_posted)
                assert (f_kind[1]);
            else
                assert (!returning);
        end
        assert (req_ready ==
                (!reset && !f_open && space && (!f_snapshot || idle)));
        assert (f_push == f_queue);
        if (f_queue)
            assert (f_wr_data == f_input);
        assert (rsp_available == f_return);
        assert (rsp_valid == (!reset && f_return));
        if (rsp_valid)
            assert ({rsp_fault, rsp_data} == f_expected);
        if (ENABLE_LCD != 0)
        begin
            assert (f_configure == (f_local_write && req_addr[3 : 2] == 0));
            assert (f_palette == (f_local_write && req_addr[3 : 2] == 1));
            if (f_local_write)
                assert (f_lcd_data == req_data[23 : 0]);
            assert (f_present == (f_accept && f_snapshot));
            assert (f_launch == (f_arrived && f_kind[1]));
`ifdef CACHED_STREAM
            assert (f_saved_mode == f_panel_only);
            assert (f_saved_network == f_network_only);
            assert (f_video == (f_launch && !f_panel_only));
            assert (f_panel ==
                    ((!lcd_bl && !f_panel_busy) ||
                     (f_launch && (f_panel_only || !f_network_only))));
`endif
            assert (f_capture == (f_offer && f_copy));
            assert (f_busy == (f_reading && f_copy));
            assert ((copying || captured) == f_busy);
        end
        else if (f_open)
            assert (!f_kind[1]);

        assert (f_phase <= F_WAIT);
        assert (active == (f_phase != F_EMPTY) && reading == f_reading);
        if (active)
        begin
            assert ({snapshot, control, write, address, mask, data} == f_word);
            if (f_copy)
                assert (!f_control && !f_write);
            if (f_control)
                assert (!f_tp_fault);
        end
        assert (f_rd_ready == (f_phase == F_EMPTY || (f_take && f_write)));
        assert (f_tp_valid == (f_offer && f_control));
        if (f_tp_valid)
            assert (f_tp_payload == {f_write, f_word[41 : 0]});
        assert (cpu_request == ((f_offer && !f_control && !f_copy) || copying));
        assert (f_ram_valid == ram_valid);
        assert (ram_valid == (!gfx_reset && (cpu_request || tp_valid)));
        if (ram_valid)
            assert (f_ram_payload ==
                    {ram_write, ram_addr[17 : 2], ram_mask, ram_data});
        if (copying)
            assert (!ram_write);
        if (f_offer && !f_control && !f_copy && !gfx_reset)
        begin
            assert (cpu_ready && ram_valid && f_ram_valid);
            assert ({ram_write, ram_addr, ram_mask, ram_data} ==
                    f_word[68 : 0]);
        end
        if (f_reading && !f_copy)
            assert (f_control ? io_response && !io_fault : cpu_response);
        assert (completed == f_toggle);
    end
end
