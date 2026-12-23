`timescale 1ps / 1ps

module controller_test
    #(parameter integer FAST_SIM = 1);
    reg clk = 1, clk_ddr = 1, clk_ref = 1, clk_ddr90 = 1;
    always
        #6000 clk = !clk;
    always
        #1500 clk_ddr = !clk_ddr;
    always
        #2500 clk_ref = !clk_ref;
    initial
    begin
        #750;
        forever
            #1500 clk_ddr90 = !clk_ddr90;
    end

    reg reset = 1, req_valid = 0, req_write = 0;
    reg [23 : 0] req_addr = 0;
    reg [127 : 0] req_data = 0;
    reg [15 : 0] req_mask = 0;
    wire calibrated, req_ready, rsp_valid;
    wire [4 : 0] debug_state;
    wire [127 : 0] rsp_data;
    wire ddr3_ck_p, ddr3_ck_n, ddr3_reset_n, ddr3_cke, ddr3_cs_n;
    wire ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_odt;
    wire [13 : 0] ddr3_addr;
    wire [2 : 0] ddr3_ba;
    wire [1 : 0] ddr3_dm, ddr3_dqs_p, ddr3_dqs_n;
    wire [15 : 0] ddr3_dq;
    xc7_ddr3 #(.FAST_SIM(FAST_SIM))
        dut(.*);

    // The pinned model defaults to 8 Gbit. Select the board's 2 Gbit x16
    // geometry and matching refresh and exit-reset intervals in ps.
    ddr3 #(.ADDR_BITS(14),
           .ROW_BITS(14),
           .TRFC_MIN(160_000),
           .TXPR(170_000))
        chip(.rst_n(ddr3_reset_n),
             .ck(ddr3_ck_p),
             .ck_n(ddr3_ck_n),
             .cke(ddr3_cke),
             .cs_n(ddr3_cs_n),
             .ras_n(ddr3_ras_n),
             .cas_n(ddr3_cas_n),
             .we_n(ddr3_we_n),
             .dm_tdqs(ddr3_dm),
             .ba(ddr3_ba),
             .addr(ddr3_addr),
             .dq(ddr3_dq),
             .dqs(ddr3_dqs_p),
             .dqs_n(ddr3_dqs_n),
             .tdqs_n(),
             .odt(ddr3_odt));

    localparam integer LAST = FAST_SIM ? 1023 : 8191;
    reg [127 : 0] memory[0 : 31], expected[0 : LAST];
    reg [23 : 0] address[0 : LAST];
    reg is_read[0 : LAST];
    integer issued = 0, replies = 0, high_water = 0, stalls = 0;

    // Check the actual row/bank/column at the chip. A mapping error shared
    // by both a write and its readback could otherwise go unnoticed.
    reg [13 : 0] row[0 : 7];
    integer refreshes = 0, commands = 0;
    time last_refresh;
    always @(posedge ddr3_ck_p)
        if (ddr3_reset_n && ddr3_cke && !ddr3_cs_n)
            case ({ddr3_ras_n, ddr3_cas_n, ddr3_we_n})
                3'b001:
                    if (calibrated)
                    begin
                        // This profile issues periodic refreshes without
                        // deferral.
                        if (last_refresh != 0)
                        begin
                            $display("REF interval %0t", $time - last_refresh);
                            if ($time - last_refresh > 7_800_000)
                                $fatal(1, "REF interval exceeded 7.8 us");
                        end
                        last_refresh = $time;
                        refreshes = refreshes + 1;
                    end
                3'b011:
                    row[ddr3_ba] = ddr3_addr;
                3'b100, 3'b101:
                    if (calibrated)
                    begin
                        if (commands >= issued ||
                            is_read[commands] !== ddr3_we_n ||
                            {row[ddr3_ba], ddr3_ba, ddr3_addr[9 : 0]} !==
                                {address[commands], 3'b0})
                            $fatal(1, "command %0d expected %h got %h/%h/%h",
                                   commands, address[commands], row[ddr3_ba],
                                   ddr3_ba, ddr3_addr[9 : 0]);
                        commands = commands + 1;
                    end
            endcase

    // One ordered response per accepted request. Capture each read's
    // expected value at acceptance, before younger writes can update it.
    always @(posedge clk)
    begin
        if (reset)
        begin
            if ({calibrated, req_ready, rsp_valid} !== 3'b000)
                $fatal(1, "transfer during reset");
            replies = 0;
        end
        else if (calibrated !== 1'b1)
        begin
            if ({req_ready, rsp_valid} !== 2'b00)
                $fatal(1, "transfer before calibration");
        end
        else
        begin
            if (req_valid && !req_ready)
                stalls = stalls + 1;
            if (rsp_valid)
            begin
                if (replies >= issued)
                    $fatal(1, "unsolicited response");
                if (is_read[replies] && rsp_data !== expected[replies])
                    $fatal(1, "burst %h expected %h received %h",
                           address[replies], expected[replies], rsp_data);
                replies = replies + 1;
            end
        end
    end

    // Enter and leave on falling edges. The 32 slots span the first and
    // last rows and columns of all eight banks.
    task automatic request
        (input integer slot,
         input wr,
         input [127 : 0] data,
         input [15 : 0] mask);
        integer lane;
        begin
            req_addr = {{14{slot[3]}}, slot[2 : 0], {7{slot[4]}}};
            req_write = wr;
            req_data = data;
            req_mask = mask;
            req_valid = 1;
            do
                @(posedge clk);
            while (req_ready !== 1'b1);
            @(negedge clk);
            req_valid = 0;
            if (wr)
                for (lane = 0; lane < 16; lane = lane + 1)
                    if (mask[lane])
                        memory[slot][8 * lane +: 8] = data[8 * lane +: 8];
            expected[issued] = memory[slot];
            address[issued] = req_addr;
            is_read[issued] = !wr;
            issued = issued + 1;
            if (issued - replies > high_water)
                high_water = issued - replies;
        end
    endtask

    task automatic read_back
        (input integer slot);
        request(slot, 0, 0, 16'hffff);
    endtask

    task automatic train;
        begin
            reset = 0;
            issued = 0;
            commands = 0;
            last_refresh = 0;
            while (calibrated !== 1'b1) @(negedge clk)
                ;
            $display("Calibrated at %0t", $time);
        end
    endtask

    // A fixed seed makes a failed sequence replayable. Vary bank, direction
    // and byte mask independently, with occasional breaks between bursts.
    task automatic random_traffic;
        integer n;
        reg [31 : 0] seq;
        begin
            seq = 32'h52454e44;
            for (n = 0; n < 4096; n = n + 1)
            begin
                seq = seq * 1664525 + 1013904223;
                if (seq[31])
                    request(seq[30 : 26], 1, {seq, ~seq, seq, ~seq},
                            seq[15 : 0]);
                else
                    read_back(seq[30 : 26]);
                if (n % 256 == 255)
                    repeat (32) @(negedge clk)
                        ;
            end
        end
    endtask

    integer i, before_mixed, before_idle;
    initial
    begin
        repeat (12) @(negedge clk)
            ;
        train();
        for (i = 0; i < 32; i = i + 1)
            request(i, 1, {4{i}} ^ 128'h0123456789abcdef_76543210fedcba98,
                    16'hffff);
        for (i = 31; i >= 0; i = i - 1)
            read_back(i);

        // Change one byte, then hold one byte. Every unselected byte
        // differs from the driven data so any mask leak is observable.
        for (i = 0; i < 16; i = i + 1)
        begin
            request(0, 1, ~memory[0], 16'h0001 << i);
            read_back(0);
            request(1, 1, ~memory[1], ~(16'h0001 << i));
            read_back(1);
        end

        // Keep mixed traffic queued across refresh and check the final
        // contents again after draining the entire pipeline.
        before_mixed = refreshes;
        if (FAST_SIM)
            for (i = 0; i < 256; i = i + 1)
            begin
                request(i % 32, 1, ~memory[i % 32], 16'h5a3c ^ i);
                read_back((i * 13) % 32);
            end
        else
            random_traffic();
        while (replies != issued) @(negedge clk)
            ;
        if (refreshes - before_mixed < 2)
            $fatal(1, "fewer than two refreshes under load");
        if (!FAST_SIM)
        begin
            before_idle = refreshes;
            repeat (2500) @(negedge clk)
                ;
            if (refreshes - before_idle < 3)
                $fatal(1, "missing refresh while idle");
        end
        for (i = 0; i < 32; i = i + 1)
            read_back(i);
        while (replies != issued) @(negedge clk)
            ;
        if (!stalls || high_water < 2 || commands != issued)
            $fatal(1, "missing DDR commands or backpressure");
        $display("%0d pin commands, %0d replies", commands, replies);
        $display("%0d refreshes, peak backlog %0d", refreshes, high_water);

        // Cancel a pending read and retrain in the short regression. The
        // model retains its refresh timestamp across reset, so a second
        // full power-up would count time in reset against its refresh limit.
        if (FAST_SIM)
        begin
            read_back(0);
            reset = 1;
            @(negedge clk);
            train();
            request(31, 1, 128'h0123456789abcdef_deadbeefcafebabe, 16'hffff);
            read_back(31);
            while (replies != issued) @(negedge clk)
                ;
        end
        repeat (32) @(negedge clk)
            ;
        if (commands != issued)
            $fatal(1, "wrong final command count");
        $display("DDR3 controller PASS");
        $finish;
    end

    initial
    begin
        repeat (FAST_SIM ? 12000 : 100000) @(posedge clk)
            ;
        $fatal(1, "timeout: controller state %d, %0d/%0d replies", debug_state,
               replies, issued);
    end
endmodule
