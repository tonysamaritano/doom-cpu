// Compare both fetch paths with identical responses, backpressure, BTB lookups
// and redirects. The slot may move the raw head, never the visible stream.
module skid_compare
    #(parameter integer DEPTH = 2, PREDICTION = 0, REDIRECT_OFFER = 1)
    (input wire clk, reset, redirect_valid,
     input wire [31 : 0] redirect_pc,
     input wire lookup_hit, lookup_taken,
     input wire [31 : 2] lookup_target,
     input wire req_ready, rsp_valid,
     input wire [31 : 0] rsp_data,
     input wire out_ready);

    localparam W = $clog2(DEPTH + 1);
    localparam P = $clog2(DEPTH);
    localparam N = 1 << P;
    wire [1 : 0] req_valid, lookup_advance, out_valid, hit, taken;
    wire [31 : 0] req_addr[0 : 1], pc[0 : 1], insn[0 : 1], successor[0 : 1];
    wire [31 : 2] lookup_pc[0 : 1];
    // Proof.cmake connects these to the two flattened instances.
    wire [31 : 0] next_pc[0 : 1], held_pc[0 : 1], delivery_pc[0 : 1];
    wire [1 : 0] held_offer, stale_offer;
    wire [W - 1 : 0] pending[0 : 1], buffered[0 : 1], stale[0 : 1];
    wire [P - 1 : 0] head[0 : 1], tail[0 : 1], prediction_tail[0 : 1];
    wire held;

    for (genvar i = 0; i < 2; i = i + 1)
    begin : path
        risc_doom_fetch #(.DEPTH(DEPTH),
                          .PREDICTION(PREDICTION),
                          .REDIRECT_OFFER(REDIRECT_OFFER),
                          .SKID(i))
            dut(.req_valid(req_valid[i]),
                .req_addr(req_addr[i]),
                .lookup_advance(lookup_advance[i]),
                .lookup_pc(lookup_pc[i]),
                .out_valid(out_valid[i]),
                .out_pc(pc[i]),
                .out_instruction(insn[i]),
                .out_hit(hit[i]),
                .out_taken(taken[i]),
                .out_next(successor[i]),
                .*);
    end

    reg started = 0;
    wire [W : 0] live = {1'b0, pending[0]} + buffered[0] - stale[0];
    always @(posedge clk)
    begin
        started <= 1;
        if (!started)
            assume (reset);
        if (redirect_valid)
            assume (redirect_pc[1 : 0] == 0);
        if (started)
        begin
            assert (req_valid[0] == req_valid[1] && req_addr[0] == req_addr[1]);
            assert (lookup_pc[0] == lookup_pc[1] &&
                    lookup_advance[0] == lookup_advance[1]);
            assert (out_valid[0] == out_valid[1] && pc[0] == pc[1]);
            if (out_valid[0] || held)
                assert ({insn[0], hit[0], taken[0], successor[0]} ==
                        {insn[1], hit[1], taken[1], successor[1]});

            // Induction relation. A held response occupies one credit
            // immediately before the raw head of the second queue.
            assert (next_pc[0] == next_pc[1]);
            assert (held_offer[0] == held_offer[1] &&
                    stale_offer[0] == stale_offer[1]);
            if (held_offer[0])
                assert (held_pc[0] == held_pc[1] &&
                        buffered[0] + pending[0] < DEPTH);
            assert (stale[0] <= pending[0] &&
                    {1'b0, buffered[0]} + pending[0] <= DEPTH);
            assert (!stale[0] || !buffered[0]);
            assert (!stale_offer[0] ||
                    (held_offer[0] && pending[0] == stale[0] && !buffered[0]));
            assert (pending[0] == pending[1] && stale[0] == stale[1]);
            assert (buffered[0] == {1'b0, buffered[1]} + held);
            assert (head[0] == head[1] - held && tail[0] == tail[1]);
            assert (tail[0] == head[0] + buffered[0][P - 1 : 0]);
            assert (delivery_pc[1] == (held ? successor[0] : delivery_pc[0]));
            if (PREDICTION != 0)
            begin
                assert (prediction_tail[0] == prediction_tail[1]);
                assert (prediction_tail[0] == head[0] + live[P - 1 : 0]);
            end
        end
    end

    // Compare only occupied slots. Empty slots can power up arbitrarily.
    for (genvar j = 0; j < N; j = j + 1)
    begin : slot
        wire [31 : 0] words[0 : 1], predictions[0 : 1];
        wire [P - 1 : 0] rank = j - head[0];
        always @(posedge clk)
            if (started && rank < buffered[0])
                assert (words[0] == words[1]);
        if (PREDICTION != 0)
        begin : metadata
            always @(posedge clk)
                if (started && rank < live)
                    assert (predictions[0] == predictions[1]);
        end
    end
endmodule
