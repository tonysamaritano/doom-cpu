// Synchronous macro pin contract. The concrete model tests stored bytes.
wire [108 * BANKS - 1 : 0] pins;
wire accepted = !reset && req_valid;
reg history = 0;
always @(posedge clk)
begin
    history <= 1;
    if (!history)
        assume (reset);
    if (history)
        assert (rsp_valid == (!reset && $past(accepted)));
    if (reset)
        assert (!rsp_valid);
end

genvar slot;
generate
    for (slot = 0; slot < BANKS; slot = slot + 1)
    begin : pin_contract
        wire ce, we;
        wire [9 : 0] row;
        wire [31 : 0] data, enables, result;
        assign {ce, we, row, data, enables, result} = pins[108 * slot +: 108];
        wire selected = accepted && |req_mask && word_address / 1024 == slot;
        always @(posedge clk)
        begin
            assert (ce == selected);
            if (selected)
                assert (row == word_address[9 : 0] && we == req_write);
        end
        genvar lane;
        for (lane = 0; lane < 4; lane = lane + 1)
        begin : byte_lane
            localparam LO = 8 * lane;
            wire read = selected && !req_write && req_mask[lane];
            always @(posedge clk)
            begin
                if (selected && req_write)
                begin
                    assert (enables[LO +: 8] == {8{req_mask[lane]}});
                    if (req_mask[lane])
                        assert (data[LO +: 8] == req_data[LO +: 8]);
                end
                if (history && !reset && $past(read))
                    assert (rsp_data[LO +: 8] == result[LO +: 8]);
            end
        end
    end
endgenerate
