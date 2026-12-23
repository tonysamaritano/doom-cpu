// The arbitrary chosen request represents every possible accepted read. Track
// its rank and returned word independently of the implementation's data FIFO.
reg started = 0;
(* anyseq *) reg choose;
localparam NO_WATCH = 0, WAIT_MEMORY = 1, WAIT_DECODE = 2;
reg [1 : 0] watch;
reg [COUNT_BITS - 1 : 0] ahead;
reg [31 : 0] wanted_pc, wanted_word;
wire [COUNT_BITS : 0] live_words = {1'b0, reserved} - {1'b0, stale};
wire [COUNT_BITS : 0] older_live = {1'b0, buffered} + {1'b0, ahead} -
                                   {1'b0, stale};
// The physical FIFO wraps at the pointer width, even for odd credit limits.
wire [PTR_BITS - 1 : 0] after_buffer = head + buffered[PTR_BITS - 1 : 0];
wire [PTR_BITS - 1 : 0] watched_slot = head + ahead[PTR_BITS - 1 : 0];

always @(posedge clk)
begin
    started <= 1;
    if (!started)
        assume (reset);
    if (redirect_valid)
        assume (redirect_pc[1 : 0] == 0);
    if (started && !reset && rsp_valid)
        assume (pending != 0);

    if (reset)
        watch <= NO_WATCH;
    else if (accepted && !discard_offer && choose)
    begin
        watch <= WAIT_MEMORY;
        ahead <= pending - response;
        wanted_pc <= req_addr;
    end
    else if (redirect_valid)
        watch <= NO_WATCH;
    else if (watch == WAIT_MEMORY && response)
    begin
        if (ahead != 0)
            ahead <= ahead - 1'b1;
        else
        begin
            assert (fresh);
            if (buffered == 0 && consume)
            begin
                assert (out_pc == wanted_pc && out_instruction == rsp_data);
                watch <= NO_WATCH;
            end
            else
            begin
                watch <= WAIT_DECODE;
                ahead <= buffered - pop;
                wanted_word <= rsp_data;
            end
        end
    end
    else if (watch == WAIT_DECODE && consume)
    begin
        if (ahead != 0)
            ahead <= ahead - 1'b1;
        else
        begin
            assert (out_pc == wanted_pc && out_instruction == wanted_word);
            watch <= NO_WATCH;
        end
    end

    if (started)
    begin
        assert ({1'b0, pending} + {1'b0, buffered} <= {1'b0, CAPACITY} &&
                stale <= pending);
        if (PIPELINED == 0)
        begin
            if (out_valid)
                assert (buffered != 0);
            if ($past(!reset &&
                      ((buffered != 0 && (consume || redirect_valid)) ||
                       (response && (!fresh || redirect_valid)))))
                assert (!new_offer);
        end
        assert (tail == after_buffer);
        if (stale != 0)
            assert (buffered == 0 && !out_valid);
        assert (!stale_offer || held_offer);
        assert (!held_offer || reserved < CAPACITY);
        assert (!held_offer || stale_offer || held_pc == next_pc);
        if (held_offer && stale_offer)
            assert (stale == pending && buffered == 0);
        assert (next_pc == delivery_pc + (live_words << 2));
        assert (delivery_pc[1 : 0] == 0);
        assert (out_valid == (!reset && !redirect_valid &&
                              (buffered != 0 ||
                               (PIPELINED != 0 && response && stale == 0))));
        if (watch == WAIT_MEMORY)
        begin
            assert (ahead < pending && ahead >= stale);
            assert (wanted_pc == delivery_pc + (older_live << 2));
        end
        if (watch == WAIT_DECODE)
        begin
            assert (ahead < buffered);
            assert (wanted_pc == delivery_pc + (ahead << 2));
            assert (wanted_word == words[watched_slot]);
        end
        if (!reset && $past(req_valid && !req_ready))
            assert (req_valid && req_addr == $past(req_addr));
        if (!reset && !redirect_valid && $past(out_valid && !out_ready))
            assert (out_valid && {out_pc, out_instruction} ==
                                     $past({out_pc, out_instruction}));
        if (!$past(reset) && $past(redirect_valid))
        begin
            assert (delivery_pc == $past(redirect_pc));
            // Only a new target accepted on the redirect edge may be live.
            assert (buffered == 0);
            assert (stale + $past(accepted && !discard_offer) == pending);
        end
        if (!$past(reset) && $past(consume))
            assert (delivery_pc == $past(delivery_pc) + 4);
    end
end
