// One reset, one arbitrary address and one full mode 0 transaction. The
// caller may change its inputs while stalled. Reset can cut any bit short.
module flash_reader_contract
    (input wire clk, cancel, offer, miso,
     input wire [21 : 0] address);
    localparam REPLY = 2 + 8 * (1 + 8 * 4) + 1;
    reg [8 : 0] cycle = 0;
    reg aborted = 0;
    wire reset = cycle == 0 || (cycle > 1 && cancel);
    wire valid = cycle == 1 || (cycle < REPLY && !aborted && offer);
    wire ready, response, cs_n, sclk, mosi;
    wire [31 : 0] data;
    flash_reader reader(.clk(clk),
                        .reset(reset),
                        .req_valid(valid),
                        .req_word(address),
                        .req_ready(ready),
                        .rsp_valid(response),
                        .rsp_data(data),
                        .cs_n(cs_n),
                        .sclk(sclk),
                        .mosi(mosi),
                        .miso(miso));

    reg [21 : 0] accepted;
    reg [6 : 0] bits = 0;
    reg [63 : 0] sent;
    reg [31 : 0] sampled;
    always @(posedge clk)
    begin
        cycle <= cycle + 1'b1;
        if (cycle > 1 && cancel)
            aborted <= 1;
        if (cycle == 1)
            accepted <= address;
        if (reset)
        begin
            assert (!ready);
            assert (!response);
        end
        if (cycle > 0)
        begin
            assert (ready == (!reset && cs_n));
            assert (response == (!reset && !aborted && cycle == REPLY));
            assert (cs_n == (aborted || cycle == 1 || cycle >= REPLY));
            if (cs_n)
                assert (!sclk && !mosi);
            if (!cs_n && sclk && !$past(sclk))
            begin
                bits <= bits + 1'b1;
                sent <= {sent[62 : 0], mosi};
                sampled <= {sampled[30 : 0], $past(miso)};
            end
            if (response)
            begin
                assert (bits == 64);
                assert (sent == {8'h03, accepted, 2'b00, 32'b0});
                assert (data == {sampled[7 : 0], sampled[15 : 8],
                                 sampled[23 : 16], sampled[31 : 24]});
            end
        end
    end
endmodule
