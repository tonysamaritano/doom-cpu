// Read both devices on the same edge. Bit 8 is held from reset. The low
// byte identifies the rising edge, as in the interpreter regression.
module input_phase
    (input wire clk);
    reg [7 : 0] edge_no = 0;
    wire reset = edge_no == 0;
    wire [31 : 0] count, levels;
    wire timer_reply, pins_reply, timer_fault, pins_fault;

    irq_timer timer(.clk(clk),
                    .reset(reset),
                    .sources(3'b0),
                    .req_valid(1'b1),
                    .req_write(1'b0),
                    .req_word(3'b0),
                    .req_mask(4'hf),
                    .req_data(32'b0),
                    .rsp_valid(timer_reply),
                    .rsp_fault(timer_fault),
                    .rsp_data(count));
    input_levels inputs(.clk(clk),
                        .reset(reset),
                        .pins({23'b0, 1'b1, edge_no}),
                        .req_valid(1'b1),
                        .req_write(1'b0),
                        .req_mask(4'hf),
                        .rsp_valid(pins_reply),
                        .rsp_fault(pins_fault),
                        .rsp_data(levels));

    always @(posedge clk)
    begin
        edge_no <= edge_no + 1;
        assert (!timer_fault && !pins_fault);
        assert (timer_reply == (edge_no >= 2));
        assert (pins_reply == timer_reply);
        if (edge_no >= 2)
        begin
            assert (count == edge_no - 2);
            assert (levels == (count < 2 ? 0 : 32'h100 | (count - 1)));
        end
    end
endmodule
