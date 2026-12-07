// Model request age with an invalidation bit for each reserved slot. A
// redirect crosses a path boundary even when both paths use the same address.
reg model_started = 0;
reg [31 : 0] model_next_pc, model_delivery_pc;
reg model_offered, model_offer_stale;
reg [31 : 0] model_held_pc;
reg model_pending, model_read_stale;
reg [31 : 0] model_read_pc;
reg model_buffered;
reg [31 : 0] model_buffer_pc, model_instruction;

wire sends_read = req_valid && req_ready;
wire redirects_offer =
         FORMAL_REDIRECT_BYPASS && redirect_valid && !model_offered;
wire current_offer = redirects_offer ||
                     (!redirect_valid && !(model_offered && model_offer_stale));
wire returns_current = model_pending && rsp_valid && !model_read_stale;
wire has_output = model_buffered || returns_current;
wire can_offer = (!model_pending || rsp_valid) &&
                 (!has_output || out_ready ||
                  (FORMAL_REDIRECT_BYPASS && redirect_valid));

always @(posedge clk)
begin
    model_started <= 1;
    if (!model_started)
        assume (reset);
    if (redirect_valid)
        assume (redirect_pc[1 : 0] == 0);
    // Memory can stall for any number of cycles. Every response belongs
    // to an earlier accepted request that survived reset.
    if (model_started && rsp_valid && !reset)
        assume (model_pending);

    if (reset)
    begin
        model_next_pc <= RESET_PC;
        model_delivery_pc <= RESET_PC;
        model_offered <= 0;
        model_pending <= 0;
        model_buffered <= 0;
    end
    else
    begin
        if (sends_read && current_offer)
            model_next_pc <=
                (redirects_offer ? redirect_pc : model_next_pc) + 32'd4;
        else if (redirect_valid)
            model_next_pc <= redirect_pc;
        if (redirect_valid)
            model_delivery_pc <= redirect_pc;
        else if (out_valid && out_ready)
            model_delivery_pc <= model_delivery_pc + 32'd4;

        model_offered <= req_valid && !req_ready;
        if (req_valid && !req_ready)
        begin
            model_held_pc <= req_addr;
            model_offer_stale <= !current_offer;
        end

        if (sends_read)
        begin
            model_pending <= 1;
            model_read_pc <= req_addr;
            model_read_stale <= !current_offer;
        end
        else if (rsp_valid)
            model_pending <= 0;
        else if (redirect_valid)
            model_read_stale <= 1;

        if (redirect_valid || out_ready)
            model_buffered <= 0;
        else if (returns_current)
        begin
            model_buffered <= 1;
            model_buffer_pc <= model_read_pc;
            model_instruction <= rsp_data;
        end
    end

    if (model_started)
    begin
        assert (req_valid == (!reset && (model_offered || can_offer)));
        assert (out_valid == (!reset && !redirect_valid && has_output));
        if (req_valid)
        begin
            assert (!model_pending || rsp_valid);
            assert (req_addr == (model_offered     ? model_held_pc
                                 : redirects_offer ? redirect_pc
                                                   : model_next_pc));
            assert (req_addr[1 : 0] == 0);
        end
        if (out_valid)
        begin
            assert (out_pc == model_delivery_pc);
            assert (out_instruction ==
                    (model_buffered ? model_instruction : rsp_data));
        end
        if (!reset && $past(req_valid && !req_ready))
            assert (req_valid && req_addr == $past(req_addr));
        if (!reset && !redirect_valid && $past(out_valid && !out_ready))
            assert (out_valid && {out_pc, out_instruction} ==
                                     $past({out_pc, out_instruction}));

        // Keep the ghost slots related to RTL state during unbounded stalls.
        assert (next_pc == model_next_pc && next_pc[1 : 0] == 0);
        assert (held_offer == model_offered && pending == model_pending &&
                buffered == model_buffered);
        assert (!(model_buffered && model_pending));
        assert (!model_offered || (!model_pending && !model_buffered));
        assert (!stale_offer || held_offer);
        if (model_buffered || (model_pending && !model_read_stale))
            assert (model_next_pc == model_delivery_pc + 32'd4);
        else
            assert (model_next_pc == model_delivery_pc);
        if (model_offered)
        begin
            assert ({held_pc, stale_offer} ==
                    {model_held_pc, model_offer_stale});
            assert (model_held_pc[1 : 0] == 0);
            if (!model_offer_stale)
                assert (model_held_pc == model_next_pc);
        end
        if (model_pending)
        begin
            assert ({packet_pc, stale_response} ==
                    {model_read_pc, model_read_stale});
            if (!model_read_stale)
                assert (model_read_pc == model_delivery_pc);
        end
        if (model_buffered)
        begin
            assert ({packet_pc, buffered_instruction} ==
                    {model_buffer_pc, model_instruction});
            assert (model_buffer_pc == model_delivery_pc);
        end
    end
end
