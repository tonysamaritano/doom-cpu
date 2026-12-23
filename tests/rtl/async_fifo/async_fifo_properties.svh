// clk2fflogic permits either clock to rise, both to rise or neither to rise.
// Require a shared reset at startup and on every reassertion. Either side
// may leave first once both clocks have sampled reset.
reg started = 0, previous_wr_reset = 1, previous_rd_reset = 1;
reg wr_cleared = 0, rd_cleared = 0;
wire resetting = wr_reset && rd_reset;
always @($global_clock)
begin
    started <= 1;
    previous_wr_reset <= wr_reset;
    previous_rd_reset <= rd_reset;
end
always @*
begin
    if (!started || (wr_reset && !previous_wr_reset) ||
        (rd_reset && !previous_rd_reset))
        assume (resetting);
    if (!resetting && previous_wr_reset && previous_rd_reset)
        assume (wr_cleared && rd_cleared);
end

// Count accepted words independently in each domain. Track the payload
// written to an arbitrary slot across every reuse of that slot.
(* anyconst *) reg [ADDR_BITS - 1 : 0] slot;
reg [ADDR_BITS : 0] writes, reads;
reg [WIDTH - 1 : 0] wanted;
always @(posedge wr_clk)
begin
    wr_cleared <= wr_reset;
    if (wr_reset)
        writes <= 0;
    else if (wr_valid && wr_ready)
    begin
        if (writes[ADDR_BITS - 1 : 0] == slot)
            wanted <= wr_data;
        writes <= writes + 1'b1;
    end
end
always @(posedge rd_clk)
begin
    rd_cleared <= rd_reset;
    if (rd_reset)
        reads <= 0;
    else if (rd_valid && rd_ready)
        reads <= reads + 1'b1;
end

function [ADDR_BITS : 0] decode_gray;
    input [ADDR_BITS : 0] gray;
    integer i;
    begin
        decode_gray[ADDR_BITS] = gray[ADDR_BITS];
        for (i = ADDR_BITS - 1; i >= 0; i = i - 1)
            decode_gray[i] = decode_gray[i + 1] ^ gray[i];
    end
endfunction

// Use modular distances including the wrap bit. The reader sees a lower
// bound on occupancy and the writer sees an upper bound.
localparam [ADDR_BITS : 0] DEPTH = 1 << ADDR_BITS;
wire [ADDR_BITS : 0] used = writes - reads;
wire [ADDR_BITS : 0] visible = decode_gray(wr_gray_sync) - reads;
wire [ADDR_BITS : 0] arriving = decode_gray(wr_gray_meta) - reads;
wire [ADDR_BITS : 0] reserved = writes - decode_gray(rd_gray_sync);
wire [ADDR_BITS : 0] releasing = writes - decode_gray(rd_gray_meta);
wire [ADDR_BITS - 1 : 0] distance = slot - reads[ADDR_BITS - 1 : 0];
wire occupied = distance < used;

always @*
begin
    if (wr_reset)
        assert (!wr_ready);
    if (rd_reset)
        assert (!rd_valid);
    if (wr_cleared)
        assert (wr_ptr == 0 && wr_gray == 0 && rd_gray_meta == 0 &&
                rd_gray_sync == 0 && writes == 0);
    if (rd_cleared)
        assert (rd_ptr == 0 && rd_gray == 0 && wr_gray_meta == 0 &&
                wr_gray_sync == 0 && reads == 0);

    // During a shared reset the two domains can clear on different edges.
    if (!resetting)
    begin
        if (wr_reset)
            assert (wr_cleared);
        if (rd_reset)
            assert (rd_cleared);
        assert (wr_ptr == writes && rd_ptr == reads);
        assert (wr_gray == (writes ^ (writes >> 1)));
        assert (rd_gray == (reads ^ (reads >> 1)));
        assert (visible <= arriving && arriving <= used);
        assert (used <= releasing && releasing <= reserved &&
                reserved <= DEPTH);
        assert (wr_ready == (!wr_reset && reserved < DEPTH));
        assert (rd_valid == (!rd_reset && visible != 0));

        if (occupied)
            assert (mem[slot] == wanted);
        if (wr_ready && writes[ADDR_BITS - 1 : 0] == slot)
            assert (!occupied);
        if (rd_valid && reads[ADDR_BITS - 1 : 0] == slot)
            assert (occupied && rd_data == wanted);
    end
end
