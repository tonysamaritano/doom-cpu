// Count from the first DDR retirement, including the start and read edges.
// Reading word zero samples all eight counts before that edge's increments.
module perf_counters
    (input wire clk, reset, retire, in_ddr, read,
     input wire [2 : 0] word,
     input wire i_accepted, i_miss, i_wait, d_accepted, d_miss, d_wait,
     output wire [31 : 0] data);
    reg active;
    always @(posedge clk)
    begin
        if (reset)
            active <= 0;
        else if (retire && in_ddr)
            active <= 1;
    end
    wire running = active || (retire && in_ddr);
    wire [7 : 0] event_mask = {d_wait, d_miss,     d_accepted, i_wait,
                               i_miss, i_accepted, retire,     1'b1};
    reg [31 : 0] counters[0 : 7];
    reg [31 : 0] snapshot[0 : 7];
    reg [2 : 0] selected;
    assign data = snapshot[selected];
    integer index;
    always @(posedge clk)
    begin
        for (index = 0; index < 8; index = index + 1)
        begin
            if (reset)
                counters[index] <= 0;
            else if (running && event_mask[index])
                counters[index] <= counters[index] + 1'b1;
            if (reset)
                snapshot[index] <= 0;
            else if (read && word == 0)
                snapshot[index] <= counters[index];
        end
        if (reset)
            selected <= 0;
        else if (read)
            selected <= word;
    end
endmodule
