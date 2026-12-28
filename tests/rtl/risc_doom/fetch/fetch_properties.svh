// The arbitrary chosen request represents every possible accepted read. Track
// its rank and returned word independently of the implementation's data FIFO.
reg started = 0;
(* anyseq *) reg choose;
localparam NO_WATCH = 0, WAIT_MEMORY = 1, WAIT_DECODE = 2, WAIT_DISCARD = 3;
reg [1 : 0] watch;
reg [COUNT_BITS - 1 : 0] ahead;
reg [31 : 0] wanted_pc, wanted_word;
reg [33 : 0] wanted_prediction;
// Include the slot in the queue seen by decode. A held word remains in
// the ring just before head because it still occupies one fetch credit.
wire [COUNT_BITS - 1 : 0] queued = buffered + held;
wire [PTR_BITS - 1 : 0] first = head - held;
wire deliver = out_valid && out_ready;
wire remove_word = queued != 0 && deliver;
wire [33 : 0] delivered_prediction = {out_hit, out_taken, out_next};
wire [COUNT_BITS : 0] live_words = {1'b0, reserved} - {1'b0, stale};
wire [COUNT_BITS : 0] older_live = {1'b0, queued} + {1'b0, ahead} -
                                   {1'b0, stale};
// The physical FIFO wraps at the pointer width, even for odd credit limits.
wire [PTR_BITS - 1 : 0] after_buffer = first + queued[PTR_BITS - 1 : 0];
wire [PTR_BITS - 1 : 0] watched_slot = first + ahead[PTR_BITS - 1 : 0];

// The live stream begins at out_pc. Each successor is recorded when
// the request is accepted, even on a hit that predicts fall-through.
if (PREDICTION != 0)
begin : check_predictions
    wire [PTR_BITS - 1 : 0] rank = watch == WAIT_MEMORY
                                       ? older_live[PTR_BITS - 1 : 0]
                                       : ahead[PTR_BITS - 1 : 0];
    wire [PTR_BITS - 1 : 0] slot = first + rank;
    wire [PTR_BITS - 1 : 0] previous = slot - 1'b1;
    wire [PTR_BITS - 1 : 0] last = with_btb.prediction_tail - 1'b1;
    wire [33 : 0] predecessor = {with_btb.predictions[previous], 2'b00};
    wire [33 : 0] newest = {with_btb.predictions[last], 2'b00};

    always @(posedge clk)
        if (started)
        begin
            assert (with_btb.prediction_tail ==
                    first + live_words[PTR_BITS - 1 : 0]);
            assert (next_pc == (live_words == 0 ? out_pc : newest[31 : 0]));
            if (watch == WAIT_MEMORY || watch == WAIT_DECODE)
            begin
                assert (wanted_pc ==
                        (rank == 0 ? out_pc : predecessor[31 : 0]));
                assert (wanted_prediction ==
                        {with_btb.predictions[slot], 2'b00});
            end
        end
    always @(posedge clk)
        if (started)
        begin
            if (held)
                assert (delivered_prediction ==
                        {with_btb.predictions[first], 2'b00});
            if (lookup_advance)
                assert (predicted_next[1 : 0] == 0);
            if (out_valid)
                assert (out_next[1 : 0] == 0);
        end
end
else
begin : check_sequential
    always @(posedge clk)
        if (started)
        begin
            assert (next_pc == out_pc + (live_words << 2));
            if (watch == WAIT_MEMORY)
                assert (wanted_pc == out_pc + (older_live << 2));
            if (watch == WAIT_DECODE)
                assert (wanted_pc == out_pc + (ahead << 2));
            if (watch == WAIT_MEMORY || watch == WAIT_DECODE)
                assert (wanted_prediction == {2'b00, wanted_pc + 32'd4});
            assert (!out_hit && !out_taken && out_next == out_pc + 4);
        end
end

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
    else if (accepted && choose)
    begin
        watch <= discard_offer ? WAIT_DISCARD : WAIT_MEMORY;
        ahead <= pending - response;
        wanted_pc <= req_addr;
        wanted_prediction <= {prediction_hit, prediction_taken, predicted_next};
    end
    else if (watch == WAIT_DISCARD || (watch == WAIT_MEMORY && redirect_valid))
    begin
        // Track a squashed read through every subsequent redirect. Each
        // response advances it, regardless of decode backpressure.
        watch <= response && ahead == 0 ? NO_WATCH : WAIT_DISCARD;
        ahead <= ahead - response;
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
            if (queued == 0 && deliver)
            begin
                assert (out_pc == wanted_pc && out_instruction == rsp_data);
                assert (delivered_prediction == wanted_prediction);
                watch <= NO_WATCH;
            end
            else
            begin
                watch <= WAIT_DECODE;
                ahead <= queued - remove_word;
                wanted_word <= rsp_data;
            end
        end
    end
    else if (watch == WAIT_DECODE && deliver)
    begin
        if (ahead != 0)
            ahead <= ahead - 1'b1;
        else
        begin
            assert (out_pc == wanted_pc && out_instruction == wanted_word);
            assert (delivered_prediction == wanted_prediction);
            watch <= NO_WATCH;
        end
    end

    if (started)
    begin
        if ($past(reset))
            assert (reserved == 0 && !held_offer && out_pc == RESET_PC &&
                    next_pc == RESET_PC);
        assert ({1'b0, pending} + {1'b0, buffered} + held <= {1'b0, CAPACITY} &&
                stale <= pending);
        // An empty slot takes the head even when decode stalls.
        if (SKID != 0)
            assert (buffered < CAPACITY);
        if (held)
        begin
            assert (SKID != 0 && out_instruction == words[first]);
            assert (delivery_pc == out_next);
        end
        if (PIPELINED == 0)
        begin
            if (out_valid)
                assert (queued != 0);
            if ($past(!reset && ((queued != 0 && (deliver || redirect_valid)) ||
                                 (response && (!fresh || redirect_valid)))))
                assert (!new_offer);
        end
        assert (tail == after_buffer);
        if (stale != 0)
            assert (queued == 0 && !out_valid);
        // With no further redirect, stale replies release their credits
        // even when decode is stalled. An old held offer can add one more
        // stale read. Pipelined fetch resumes as soon as space is visible.
        if (!$past(reset || redirect_valid))
        begin
            if ($past(stale != 0 && response && !(accepted && discard_offer)))
                assert (stale + 1'b1 == $past(stale));
            assert (live_words == $past(live_words + lookup_advance - deliver));
        end
        if (PIPELINED != 0 && !reset && !redirect_valid)
            assert (req_valid == (reserved < CAPACITY));
        assert (!stale_offer || held_offer);
        assert (!held_offer || reserved < CAPACITY);
        assert (!held_offer || stale_offer || held_pc == next_pc);
        if (held_offer && stale_offer)
            assert (stale == pending && queued == 0);
        assert (lookup_advance == (accepted && !discard_offer));
        if (lookup_advance)
        begin
            if (!redirect_valid)
                assert (req_addr == {lookup_pc, 2'b00});
            assert (prediction_hit ==
                    (PREDICTION != 0 && !redirect_valid && lookup_hit));
            assert (prediction_taken == (prediction_hit && lookup_taken));
            assert (predicted_next ==
                    (prediction_taken ? {lookup_target, 2'b00} : req_addr + 4));
        end
        assert (out_pc[1 : 0] == 0);
        if (req_valid)
            assert (req_addr[1 : 0] == 0);
        assert (out_valid ==
                (!reset && !redirect_valid &&
                 (queued != 0 || (PIPELINED != 0 && response && stale == 0))));
        if (watch == WAIT_MEMORY)
            assert (ahead < pending && ahead >= stale);
        if (watch == WAIT_DISCARD)
            assert (ahead < stale);
        // Unmapped instruction reads reply with the illegal word zero.
        // No killed reply may enter the FIFO or bypass to the decoder.
        if ((watch == WAIT_DISCARD ||
             (watch == WAIT_MEMORY && redirect_valid)) &&
            response && ahead == 0)
        begin
            assert (!push && !out_valid && !deliver);
            if (!redirect_valid)
                assert (!fresh);
        end
        if (watch == WAIT_DECODE)
        begin
            assert (ahead < queued);
            assert (wanted_word == words[watched_slot]);
            if (wanted_word == 0 && redirect_valid)
                assert (!out_valid);
        end
        if (!reset && $past(req_valid && !req_ready))
            assert (req_valid && req_addr == $past(req_addr));
        if (!reset && !redirect_valid && $past(out_valid && !out_ready))
            assert (out_valid &&
                    {out_pc, out_instruction, delivered_prediction} ==
                        $past({out_pc, out_instruction, delivered_prediction}));
        if (!$past(reset) && $past(redirect_valid))
        begin
            assert (out_pc == $past(redirect_pc));
            // Only a new target accepted on the redirect edge may be live.
            assert (queued == 0);
            assert (stale + $past(accepted && !discard_offer) == pending);
        end
        if (!$past(reset) && $past(deliver))
            assert (out_pc == $past(out_next));
    end
end
