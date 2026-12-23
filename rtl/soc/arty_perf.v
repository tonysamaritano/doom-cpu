// Start on the first retired instruction in DDR. The guest reads a counter
// before sending the frame marker. Freeze all counters on that same edge.
module arty_perf
    (input wire clk, reset, retire, in_ddr, read,
     input wire [2 : 0] word,
     input wire i_accepted, i_miss, i_wait, d_accepted, d_miss, d_wait,
     output reg [31 : 0] data);
    reg active, frozen;
    always @(posedge clk)
    begin
        if (reset)
        begin
            active <= 0;
            frozen <= 0;
        end
        else
        begin
            if (retire && in_ddr)
                active <= 1;
            if (active && read)
                frozen <= 1;
        end
    end
    wire starting = !active && retire && in_ddr;
    wire running = (active || starting) && !frozen && !read;
    wire [7 : 0] event_mask = {d_wait, d_miss,     d_accepted, i_wait,
                               i_miss, i_accepted, retire,     1'b1};
    reg [31 : 0] counters[0 : 7];
    integer index;
    always @(posedge clk)
    begin
        for (index = 0; index < 8; index = index + 1)
        begin
            if (reset)
                counters[index] <= 0;
            else if (running && event_mask[index])
                counters[index] <= counters[index] + 1'b1;
        end
        if (read)
            data <= counters[word];
    end
endmodule
