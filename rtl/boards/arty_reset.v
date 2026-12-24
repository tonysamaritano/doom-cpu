// Wait for stable PLLs before releasing the DDR controller (2^19 cycles).
module arty_startup
    (input wire clk, locked, cpu_locked, reset_n,
     output wire reset);
    (* async_reg = "true" *) reg [1 : 0] run_sync;
    reg [19 : 0] startup;
    initial
    begin
        run_sync = 0;
        startup = 0;
    end
    assign reset = !startup[19];
    always @(posedge clk)
    begin
        run_sync <= {run_sync[0], locked && cpu_locked && reset_n};
        if (!run_sync[1])
            startup <= 0;
        else if (reset)
            startup <= startup + 1'b1;
    end
endmodule

// Register the shared launch for all three domains. A single low sample
// restarts the 20-edge qualification (240 ns at 83.33 MHz). This gives even
// the 25 MHz domain six periods to drain its two reset synchronizer stages
// and reset the FIFOs before any domain can resume.
module arty_calibration
    (input wire clk, calibrated,
     output reg mem_run);
    reg [4 : 0] stable;
    initial
    begin
        stable = 0;
        mem_run = 0;
    end
    always @(posedge clk)
    begin
        if (!calibrated)
        begin
            stable <= 0;
            mem_run <= 0;
        end
        else if (!mem_run)
        begin
            stable <= stable + 1'b1;
            mem_run <= stable == 19;
        end
    end
endmodule

// The inputs share one registered source. Separate pins let the simulation
// exercise the routing delay to each destination independently.
module arty_run_sync
    (input wire cpu_clk, gfx_clk, cal_cpu, cal_gfx,
     output wire running, gfx_ok);
    // Shared cold reset cancels all queued work. The boot CPU is released
    // last so its first request cannot precede the slower graphics reset.
    // Assert graphics reset after two samples of calibration loss, before
    // a cleared CPU write pointer could be mistaken for a new command.
    (* async_reg = "true", keep = 1 *) reg [1 : 0] gfx_run;
    (* async_reg = "true", keep = 1 *) reg [3 : 0] cpu_run;
    (* async_reg = "true" *) reg [1 : 0] cpu_calibrated;
    assign running = cpu_calibrated[1] && cpu_run[3];
    initial
    begin
        gfx_run = 0;
        cpu_run = 0;
        cpu_calibrated = 0;
    end
    always @(posedge gfx_clk)
        gfx_run <= {gfx_run[0], cal_gfx};
    // On loss of calibration, stop the CPU directly. Routing assertion
    // through gfx_clk would let a cleared completion toggle resemble an ACK.
    always @(posedge cpu_clk)
    begin
        cpu_calibrated <= {cpu_calibrated[0], cal_cpu};
        cpu_run <= {cpu_run[2 : 0], gfx_run[1]};
    end
    assign gfx_ok = gfx_run[1];
endmodule
