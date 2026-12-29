// Exercise the same latched words that the launcher reads. Use a shorter
// sample period to check boundary cases without an XADC simulation model.
module meter_check;
`include "meter_regs.vh"
    reg clk = 0, reset = 1, valid = 0, read = 0;
    reg [3 : 0] word;
    reg[95 : 0] sample = {12'd2400, 12'd2457, 12'd1350, 12'd1360,
                          12'd420,  12'd0,    12'd600,  12'd3500};
    wire [31 : 0] data;
    power_meter #(.CLOCK_HZ(METER_HZ * 16))
        meter(.*);
    always
        #1 clk = !clk;

    task automatic check
        (input [3 : 0] index,
         input [31 : 0] expected);
        begin
            read = 1;
            word = index;
            @(negedge clk);
            if (data !== expected)
                $fatal(1, "word %d expected %h, got %h", index, expected, data);
            read = 0;
        end
    endtask

    task automatic reject
        (input integer offset,
         input [11 : 0] bad,
         input [31 : 0] next_epoch);
        reg [11 : 0] good;
        begin
            good = sample[offset +: 12];
            sample[offset +: 12] = bad;
            repeat (32) @(negedge clk)
                ;
            check(METER_EPOCH, 0);
            sample[offset +: 12] = good;
            repeat (32) @(negedge clk)
                ;
            check(METER_EPOCH, next_epoch);
        end
    endtask

    initial
    begin
        @(negedge clk);
        reset = 0;
        check(METER_EPOCH, 0);
        valid = 1;
        repeat (15) @(negedge clk)
            ;
        check(METER_EPOCH, 1);
        check(METER_COUNT, 1);
        check(METER_INPUT, {8'b0, sample[23 : 0]});
        check(METER_EXTERNAL, {8'b0, sample[47 : 24]});
        check(METER_CORE, {8'b0, sample[71 : 48]});
        check(METER_DIE, {8'b0, sample[95 : 72]});
        sample[23 : 12] = 800;
        repeat (10) @(negedge clk)
            ;
        // A new tick cannot tear a previously latched snapshot.
        check(METER_INPUT, {8'b0, 12'd600, 12'd3500});
        check(METER_BOARD_LO, 3500 * 600);
        check(METER_CORE_LO, 1360 * 420);
        check(METER_COUNT, 1);
        check(METER_EPOCH, 1);
        check(METER_BOARD_LO, 3500 * (600 + 800));
        check(METER_COUNT, 2);

        // Cross the low-word carry with continuous samples.
        repeat (16 * 2000 - 7) @(negedge clk)
            ;
        check(METER_EPOCH, 1);
        check(METER_COUNT, 2002);
        check(METER_BOARD_LO, 32'd3500 * (600 + 2001 * 800));
        check(METER_BOARD_HI, 1);
        check(METER_CORE_LO, 1360 * 420 * 2002);
        check(METER_CORE_HI, 0);
        valid = 0;
        repeat (32) @(negedge clk)
            ;
        check(METER_EPOCH, 0);
        valid = 1;
        repeat (16) @(negedge clk)
            ;
        check(METER_EPOCH, 2);
        reject(0, 2735, 3);
        reject(0, 4095, 4);
        reject(12, 0, 5);
        reject(12, 4095, 6);
        reject(36, 0, 7);
        reject(36, 4095, 8);
        reject(48, 1000, 9);
        reject(48, 1800, 10);
        reset = 1;
        @(negedge clk);
        check(METER_EPOCH, 0);
        check(METER_COUNT, 0);
        $display("PASS meter snapshots, carry, gaps, clipping and reset");
        $finish;
    end
endmodule
