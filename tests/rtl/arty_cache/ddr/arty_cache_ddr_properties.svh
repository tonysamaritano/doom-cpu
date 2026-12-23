// The upstream FIFO supplies one ordered command per valid/ready handshake.
// The cache permits only one read from acceptance through the final fill.
// Stores may arrive at any time. No stability is needed for unaccepted data.
//
// DDR returns the oldest outstanding beat, including a reply for each write.
// It cannot answer in the acceptance cycle. Reset cancels all old replies.
// Reply data, backpressure and latency are arbitrary. Progress requires a
// running clock, no further reset, eventual ready on a held offer and an
// eventual reply for each accepted beat. Safety needs no fairness bound.

// Model one pending store or the remaining beats of one read. Keep the
// read's destination until its fourth fill, even when issuing later stores.
reg initialized = 0;
reg writing, reading_line, bank;
reg [27 : 2] destination;
reg [3 : 0] enables;
reg [31 : 0] payload;
reg [21 : 0] base;
reg [2 : 0] requested, answered;
reg [4 : 0] depth, head, older;
reg filling, toggle;
reg [127 : 0] response;

wire need_read = reading_line && requested < 4;
wire pending = writing || need_read;
wire offer = !reset && pending && depth < 16;
wire send = offer && req_ready;
wire available = !reset && (!pending || (send && (writing || requested == 3)));
wire accept_line = available && valid && !store;
wire [4 : 0] next_depth = depth + send - rsp_valid;

// In issue order the outstanding queue consists of older stores, one
// contiguous read span, then younger stores. Count them without using
// the DUT tag RAM, request pointer, reply pointer or transfer decisions.
wire [4 : 0] end_reads = older + requested - answered;
wire receive = rsp_valid && older == 0 && requested != answered;
wire finish = filling && answered == 4;

always @*
begin
    if (!initialized)
        assume (reset);
    if (!reset && rsp_valid)
        assume (depth != 0);
    if (accept_line)
        assume (!reading_line);
end

always @(posedge clk)
begin
    initialized <= 1;
    if (reset)
    begin
        writing <= 0;
        reading_line <= 0;
        requested <= 0;
        answered <= 0;
        depth <= 0;
        head <= 0;
        older <= 0;
        filling <= 0;
        toggle <= 0;
    end
    else
    begin
        depth <= next_depth;
        if (rsp_valid)
            head <= head + 1'b1;
        if (available)
        begin
            writing <= valid && store;
            payload <= data;
            destination <= addr;
            enables <= mask;
        end
        if (accept_line)
        begin
            base <= addr[27 : 6];
            bank <= operand;
            older <= next_depth;
            reading_line <= 1;
        end
        else if (rsp_valid && older != 0)
            older <= older - 1'b1;
        if (send && need_read)
            requested <= requested + 1'b1;
        filling <= receive;
        if (receive)
        begin
            answered <= answered + 1'b1;
            response <= rsp_data;
        end
        if (finish)
        begin
            requested <= 0;
            answered <= 0;
            reading_line <= 0;
            toggle <= !toggle;
        end
    end
end

always @*
begin
    if (reset)
        assert (!ready && !req_valid);
    if (initialized)
    begin
        assert (depth <= 16 && older <= depth && end_reads <= depth);
        assert (answered <= requested && requested <= 4);
        assert (reading_line || (requested == 0 && older == 0));
        assert (older == 0 || answered == 0);
        assert (!need_read || (!writing && end_reads == depth));
        assert (!filling || answered > 0);
        assert (answered != 4 || filling);

        assert (retired == head && sent == head + depth);
        assert (issuing == pending);
        assert (ready == available && req_valid == offer);
        // A held store waits only for ring space and controller ready.
        // Before the final fill each reply removes one older store or
        // one of the four read beats. If the queue empties first, the
        // next read must already be offered. Younger stores never delay it.
        if (!reset && reading_line && !finish)
        begin
            if (depth == 0)
                assert (req_valid && !req_write);
            else
                assert (older != 0 || requested > answered);
        end
        if (pending)
        begin
            assert (req_write == writing);
            assert (req_data == {4{payload}});
            if (writing)
                assert (req_addr == destination[27 : 4]);
            else
                assert (req_addr == {base, requested[1 : 0]} &&
                        req_mask == 16'hffff);
        end

        assert (returned == answered[1 : 0]);
        if (reading_line)
            assert (line == base && target_d == bank);
        assert (i_fill == (filling && !bank));
        assert (d_fill == (filling && bank));
        if (filling)
        begin
            assert (fill_addr == {base, answered[1 : 0] - 1'b1});
            assert (fill_data == response);
        end
        assert (complete == toggle);
    end
end

genvar lane, slot;
generate
    for (lane = 0; lane < 4; lane = lane + 1)
    begin : byte_lanes
        always @*
            if (initialized && writing)
                assert (req_mask[4 * lane +: 4] ==
                        (destination[3 : 2] == lane ? enables : 4'b0));
    end
    for (slot = 0; slot < 16; slot = slot + 1)
    begin : reply_order
        wire [3 : 0] offset = slot - head[3 : 0];
        always @*
            if (initialized && offset < depth)
                assert (reads[slot] == (offset >= older && offset < end_reads));
    end
endgenerate
