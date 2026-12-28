// Check one transition from any state, including a low-word carry or wrap.
// Decode the published word indices independently of the RTL generator.
reg f_past = 0;
wire f_readable = req_word < 2 || req_word == 4 || req_word == 5;
wire f_writable = req_word == 2 || req_word == 3 || req_word == 5;
wire f_ok = &req_mask && (req_write ? f_writable : f_readable);
wire f_write = req_valid && req_write && f_ok;
wire f_commit = f_write && req_word == 3;
wire [SOURCE_COUNT : 0] f_levels = {sources, due};

always @(posedge clk)
begin
    f_past <= 1;
    assert (req_ready == !reset);
    if (reset)
        assert (!irq);
    if (f_past)
    begin
        assert (irq == (!reset && $past(!reset && (f_levels & enabled) != 0)));
        assert (rsp_valid == (!reset && $past(!reset && req_valid)));
        assert (rsp_fault == (rsp_valid && !$past(f_ok)));
        if (rsp_valid && !rsp_fault && !$past(req_write))
            case ($past(req_word))
                0:
                    assert (rsp_data == $past(count[31 : 0]));
                1:
                    assert (rsp_data == $past(count[63 : 32]));
                4:
                    assert (rsp_data == $past(f_levels));
                5:
                    assert (rsp_data == $past(enabled));
                default:
                    assert (0);
            endcase
        if ($past(reset))
        begin
            assert (count == 0 && enabled == 0 && !due);
            assert (&deadline && &staged);
        end
        else
        begin
            assert (count == $past(count) + 64'd1);
            assert (enabled == ($past(f_write && req_word == 5)
                                    ? $past(req_data[SOURCE_COUNT : 0])
                                    : $past(enabled)));
            assert (staged == ($past(f_write && req_word == 2)
                                   ? $past(req_data)
                                   : $past(staged)));
            if ($past(f_commit))
            begin
                assert (deadline == $past({req_data, staged}));
                assert (!due);
            end
            else
            begin
                assert (deadline == $past(deadline));
                assert (due == $past(!(&deadline) && deadline <= count));
            end
        end
    end
end
