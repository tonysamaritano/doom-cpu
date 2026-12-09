reg formal_setup_initialized = 0;
always @(posedge clk)
begin
    formal_setup_initialized <= 1;
    if (!formal_setup_initialized)
        assume (reset);
    else
    begin
        // State encodings are contiguous from IDLE through WALL_PIXEL.
        assert (state <= WALL_PIXEL);
        if ($past(reset))
            assert (state == IDLE && !reading);

        // Directory length is a power of two in words, with mask width at
        // most fifteen and the inclusive last byte always in byte lane 3.
        assert (!column_mask[15] && !directory_index[15]);
        assert (directory_last[31 : 17] == 0 && directory_last[1 : 0] == 3);

        // For lower divisors the restoring recurrence keeps the remainder
        // below the divisor. A high-bit divisor cannot subtract from the
        // first 31 dividend bits. At the last step it subtracts from the
        // full 0xffffffff, giving a result below 0x80000000.
        assert (!remainder[31]);
        if (divide_steps != 0)
        begin
            assert (remainder < divisor);
            if (divisor[31])
            begin
                case (divide_steps)
                    1:
                        assert (remainder == 32'h3fffffff);
                    2:
                        assert (remainder == 32'h0fffffff);
                    3:
                        assert (remainder == 32'h03ffffff);
                    4:
                        assert (remainder == 32'h00ffffff);
                    default:
                        assert (0);
                endcase
            end
        end
    end
end

`ifdef TEXEL_SETUP_ENDPOINT_FORMAL
wire formal_wall_active = state >= WALL_VALIDATE && state <= WALL_PIXEL;
reg formal_started_wall;
always @(posedge clk)
begin
    // The wrapper dequeues setup work only while idle and keeps the active
    // wall bank referenced through completion. Response timing and other
    // endpoint inputs remain arbitrary here.
    assume (!start || (!reset && !active));
    if (reset)
        formal_started_wall <= 0;
    else if (start || done)
        formal_started_wall <= start && start_wall;

    if (formal_setup_initialized)
    begin
        if (!reset && $past(!reset && formal_started_wall && !done))
            assume (wall_context == $past(wall_context));

        if ($past(reset))
            assert (!active && !reading);
        else
            assert (active == ($past(active) ? !$past(done) : $past(start)));

        if (formal_wall_active)
            assert (formal_started_wall);
        if (done)
            assert (active && !read_valid);
        if (!active || reset)
            assert (!read_valid && !pixel_valid);
        if (!reset && $past(read_valid && !read_ready))
            assert (read_valid && read_addr == $past(read_addr));
    end
end
`endif
