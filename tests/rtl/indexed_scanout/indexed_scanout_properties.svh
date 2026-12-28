// Induction over one arbitrary edge. Every reachable busy state has a
// positive rank that falls on every edge, with no assumption about space.
// Per part: one wait, 3 seed clocks, 2 per sample, 2 folds, 28 header
// halfwords, 1 commit. The shorter palette only reduces the upper bound.
localparam integer F_WAIT = 1 << WAIT_BITS;
localparam integer F_PART = F_WAIT + 1314;
wire [31 : 0] f_samples = colors ? 256 : 640;
wire f_legal =
         idle || (part <= 50 && state <= COMMIT &&
                  (state < SEED || state == COMMIT ||
                   (state == HEADER                       ? halfword < 28
                    : state == REQUEST || state == SAMPLE ? halfword < f_samples
                                                          : halfword == 0)));
reg [31 : 0] f_left;
always @*
begin
    case (state)
        RESERVE:
            f_left = F_PART - waited;
        SEED:
            f_left = 34 + 2 * f_samples;
        HIGH:
            f_left = 33 + 2 * f_samples;
        LOW:
            f_left = 32 + 2 * f_samples;
        REQUEST:
            f_left = 31 + 2 * (f_samples - halfword);
        SAMPLE:
            f_left = 30 + 2 * (f_samples - halfword);
        FOLD:
            f_left = 31;
        CARRY:
            f_left = 30;
        HEADER:
            f_left = 29 - halfword;
        COMMIT:
            f_left = 1;
        default:
            f_left = 0;
    endcase
end
wire [31 : 0] f_rank = idle ? 0 : (50 - part) * F_PART + f_left;
reg f_past = 0;
always @(posedge clk)
begin
    f_past <= 1;
    if (f_legal && !idle)
        assert (f_rank > 0 && f_rank <= 51 * F_PART);
    if (state == RESERVE || reset)
        assert (!put && !commit);
    if (f_past && $past(reset))
        assert (idle && frames == 0 && sequence_id == 32'hffffffff);
    else if (f_past && $past(f_legal))
    begin
        assert (f_legal);
        if (!$past(idle))
            assert (f_rank < $past(f_rank));
        assert (sequence_id == $past(sequence_id) + $past(launch && idle));
        assert (frames == $past(frames) + $past(commit && colors));
        if (state == RESERVE)
            assert (waited ==
                    ($past(state == RESERVE) ? $past(waited) + 1'b1 : 0));
        if ($past(state == RESERVE))
        begin
            assert (idle == $past(!space && &waited));
            assert ((state == SEED) == $past(space));
        end
        if ($past(state >= SEED))
            assert (idle == $past(commit && colors));
    end
end
