// Only model the XADC register handshake. Tag each reply with its address
// and a nonzero low nibble so a shifted channel or bit is observable.
module XADC
    #(parameter INIT_40 = 0, INIT_41 = 0, INIT_42 = 0, INIT_48 = 0, INIT_49 = 0)
    (input wire DCLK, DEN, DWE, RESET, CONVST, CONVSTCLK, VP, VN,
     input wire [6 : 0] DADDR,
     input wire [15 : 0] DI, VAUXP, VAUXN,
     output reg EOS = 0, DRDY = 0,
     output reg [15 : 0] DO,
     output wire BUSY, EOC, JTAGBUSY, JTAGLOCKED, JTAGMODIFIED, OT, ALM,
                 CHANNEL, MUXADDR);
    reg [6 : 0] channel;
    reg [3 : 0] token = 0;
    integer delay_left = 0;
    initial
        if (INIT_40 != 0 || INIT_41 != 16'h4f0f || INIT_42 != 16'h0400 ||
            INIT_48 != 16'h4701 || INIT_49 != 16'h0006)
            $fatal(1, "Wrong simultaneous channel configuration");
    always @(posedge DCLK)
    begin
        if (EOS)
            token <= token + 1'b1;
        if (DEN)
        begin
            if (delay_left != 0 || DWE)
                $fatal(1, "Overlapping read or write to XADC");
            channel <= DADDR;
            delay_left <= 3;
        end
        else if (delay_left != 0)
            delay_left <= delay_left - 1;
        DRDY <= delay_left == 1;
        if (delay_left == 1)
            DO <= {1'b0, channel, token, 4'hb};
    end
endmodule

module drp_check;
    reg clk = 0, reset = 1;
    wire valid;
    wire[95 : 0] sample;
    arty_xadc reader(.*);
    always
        #1 clk = !clk;

    task automatic scan;
        begin
            reader.adc.EOS = 1;
            @(negedge clk);
            reader.adc.EOS = 0;
        end
    endtask

    integer count = 0;
    always @(posedge clk)
        if (valid)
        begin
            // Die, aux, BRAM, core V, core I, external V, input I, input V.
            // A stale channel from either interrupted scan has a different tag.
            if (sample !== (count == 0 ? 96'h001_021_061_011_1a1_121_191_111
                                       : 96'h004_024_064_014_1a4_124_194_114))
                $fatal(1, "Unexpected channel packing %h", sample);
            count = count + 1;
        end

    initial
    begin
        repeat (5) @(negedge clk)
            ;
        reset = 0;
        scan();
        repeat (60) @(negedge clk)
            ;
        if (count != 1)
            $fatal(1, "Expected exactly one valid pulse");
        scan();
        repeat (14) @(negedge clk)
            ;
        scan();
        repeat (60) @(negedge clk)
            ;
        if (count != 1)
            $fatal(1, "Published an incomplete scan");
        scan();
        repeat (60) @(negedge clk)
            ;
        if (count != 2)
            $fatal(1, "No recovery after interrupted scan");
        $display("PASS XADC channel order, interruption and recovery");
        $finish;
    end
endmodule
