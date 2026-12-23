// One step is one CPU edge. Reset initially and at any later point cancels
// all obligations. An instruction bank treats all inputs as reads. No
// assumptions on request spacing, stall length, hit/miss decisions, RAM
// contents or the address after acceptance.
reg f_started = 0;
wire f_push = valid && ready;
wire f_post = command && grant && command_write;
wire f_hit = state == LOOKUP && !store && hit;
wire f_pop = f_post || f_hit || state == REPLAY;

// A FIFO of requests up to the edge which launches their registered reply.
// Only the instruction bank can reserve a second word, on a lookup miss.
reg [1 : 0] f_count;
reg [27 : 2] f_first, f_second;
reg f_write, f_reply, f_load;
reg [31 : 0] f_word;
always @(posedge clk)
begin
    f_started <= 1;
    if (reset)
    begin
        f_count <= 0;
        f_reply <= 0;
    end
    else
    begin
        f_count <= f_count + f_push - f_pop;
        if (f_pop && f_count == 2)
            f_first <= f_second;
        if (f_push)
        begin
            if (f_count == 0 || (f_count == 1 && f_pop))
            begin
                f_first <= addr;
                f_write <= READ_ONLY == 0 && write;
            end
            else
                f_second <= addr;
        end
        f_reply <= f_pop;
        f_load <= !f_write;
        f_word <= beat[f_first[3 : 2] * 32 +: 32];
    end
end

// Count a miss only on grant. A pending fill may wait indefinitely, but
// only a matching finish can authorize a retry and subsequent reply.
reg f_missed, f_pending, f_filled, f_update;
reg [INDEX_BITS : 0] f_clear;
always @(posedge clk)
begin
    if (reset)
    begin
        f_missed <= 0;
        f_pending <= 0;
        f_filled <= 0;
        f_update <= 0;
        f_clear <= 1 << INDEX_BITS;
    end
    else
    begin
        if (state == LOOKUP && !store && !hit)
            f_missed <= 1;
        if (miss)
        begin
            f_missed <= 0;
            f_pending <= 1;
        end
        if (f_pending && finish)
        begin
            f_pending <= 0;
            f_filled <= 1;
        end
        if (f_pop)
            f_filled <= 0;
        f_update <= f_post && hit;
        if (f_clear != 0)
            f_clear <= f_clear - 1'b1;
    end
end

// The oldest request's rank must decrease on every unblocked edge.
// Consequently eventual grant for a held command and eventual finish for
// a granted refill imply eventual response, with no fixed latency bound.
wire [2 : 0] f_rank = state == LOOKUP      ? 5
                      : state == OFFER     ? 4
                      : state == WAIT_FILL ? 3
                      : state == RETRY     ? 2
                      : state == REPLAY    ? 1
                                           : 0;
wire f_blocked = (command && !grant) || (f_pending && !finish);
reg f_progress, f_stall;
reg [2 : 0] f_last_rank;
always @(posedge clk)
begin
    f_progress <= !reset && f_count != 0 && !f_pop;
    f_stall <= f_blocked;
    f_last_rank <= f_rank;
end

always @*
begin
    if (!f_started)
        assume (reset);
    if (reset)
        assert (!ready && !command && !miss && !rsp_valid);
    else
    begin
        assert (rsp_valid == f_reply);
        if (rsp_valid && f_load)
            assert (rsp_data == f_word);
        assert (f_clear <= (1 << INDEX_BITS));
        assert ((state == CLEAR) == (f_clear != 0));
        if (f_clear != 0)
            assert (clear_index == -f_clear[INDEX_BITS - 1 : 0]);
        assert (update == f_update && (state == UPDATE) == f_update);
        if (update)
            assert (address == f_first &&
                    cpu_beat == f_first[INDEX_BITS + 5 : 4]);
        assert (ready ==
                (state == IDLE || (READ_ONLY != 0 && state == LOOKUP)));

        assert ((f_rank != 0) == (f_count != 0));
        assert (f_count <= (READ_ONLY != 0 ? 2 : 1));
        if (f_count != 0)
        begin
            assert (address == f_first && store == f_write);
            if (READ_ONLY != 0)
                assert (!f_write);
            if (state == LOOKUP)
                assert (f_count == 1);
            else
            begin
                assert (!f_write && younger == (f_count == 2));
                if (younger)
                    assert (younger_addr == f_second);
            end
        end
        if (f_pop)
            assert (f_count != 0 && f_post == f_write);
        if (f_push && !f_pop)
            assert (f_count < (READ_ONLY != 0 ? 2 : 1));
        if (f_progress)
            assert (f_stall ? f_rank == f_last_rank : f_rank < f_last_rank);

        // Stalling keeps the oldest FIFO entry. Its direction and entire
        // address must remain on the port until the command is granted.
        assert (command == (f_missed || (f_count != 0 && f_write)));
        if (command)
            assert (command_addr == f_first && command_write == f_write);
        assert (miss == (f_missed && grant));
        assert (f_missed == (state == OFFER));
        assert (f_pending == (state == WAIT_FILL));
        assert (f_filled == (state == RETRY || state == REPLAY));
        assert (install == (f_pending && finish));
        if (install)
            assert (index == f_first[INDEX_BITS + 5 : 6]);
        if (f_push)
            assert (lookup && cpu_beat == addr[INDEX_BITS + 5 : 4]);
        if (state == RETRY)
            assert (lookup && cpu_beat == f_first[INDEX_BITS + 5 : 4]);
        if (state == REPLAY)
        begin
            assert (f_progress && f_last_rank == 2);
            if (f_count == 2)
                assert (lookup && cpu_beat == f_second[INDEX_BITS + 5 : 4]);
        end
    end
end
