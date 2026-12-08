module sram_arbiter_properties
    #(parameter integer REQUESTERS = 3)
    (input wire clk, reset, ram_rsp_valid, other_rsp_valid,
     input wire [31 : 0] ram_rsp_data, other_rsp_data,
     input wire [REQUESTERS - 1 : 0] req_valid, req_write,
     input wire [32 * REQUESTERS - 1 : 0] req_addr, req_data,
     input wire [4 * REQUESTERS - 1 : 0] req_mask);

    wire [REQUESTERS - 1 : 0] req_ready, rsp_valid, other_ready;
    wire [31 : 0] rsp_data;
    wire ram_req_valid, ram_req_write, other_valid, other_write;
    wire [31 : 0] ram_req_addr, ram_req_data, other_addr, other_data;
    wire [3 : 0] ram_req_mask, other_mask;

    sram_arbiter #(.REQUESTERS(REQUESTERS))
        dut(.clk(clk),
            .reset(reset),
            .req_valid(req_valid),
            .req_write(req_write),
            .req_addr(req_addr),
            .req_data(req_data),
            .req_mask(req_mask),
            .req_ready(req_ready),
            .rsp_valid(rsp_valid),
            .rsp_data(rsp_data),
            .ram_req_valid(ram_req_valid),
            .ram_req_write(ram_req_write),
            .ram_req_addr(ram_req_addr),
            .ram_req_data(ram_req_data),
            .ram_req_mask(ram_req_mask),
            .ram_rsp_valid(ram_rsp_valid),
            .ram_rsp_data(ram_rsp_data));

    // Compare two copies whose SRAM responses can differ on every cycle.
    sram_arbiter #(.REQUESTERS(REQUESTERS))
        other(.clk(clk),
              .reset(reset),
              .req_valid(req_valid),
              .req_write(req_write),
              .req_addr(req_addr),
              .req_data(req_data),
              .req_mask(req_mask),
              .req_ready(other_ready),
              .rsp_valid(),
              .rsp_data(),
              .ram_req_valid(other_valid),
              .ram_req_write(other_write),
              .ram_req_addr(other_addr),
              .ram_req_data(other_data),
              .ram_req_mask(other_mask),
              .ram_rsp_valid(other_rsp_valid),
              .ram_rsp_data(other_rsp_data));

    reg have_previous_cycle = 0;
    always @(posedge clk)
    begin
        have_previous_cycle <= 1;
        begin : complete_grant
            assert (ram_req_valid == (!reset && |req_valid));
        end
        begin : no_response_credit
            assert (req_ready == other_ready);
            assert (ram_req_valid == other_valid);
            if (ram_req_valid)
                assert (
                    {ram_req_write, ram_req_addr, ram_req_data, ram_req_mask} ==
                    {other_write, other_addr, other_data, other_mask});
        end
        begin : response_data
            assert (rsp_data == ram_rsp_data);
        end
        begin : exactly_one_owner
            if (have_previous_cycle && !reset && ram_rsp_valid &&
                $past(ram_req_valid))
                assert ($onehot(rsp_valid));
        end
        begin : reset_cancels_response
            if (reset)
                assert (rsp_valid == 0);
        end
    end

    genvar i;
    generate
        for (i = 0; i < REQUESTERS; i = i + 1)
        begin : requester
            localparam [REQUESTERS - 1 : 0] HIGHER_PRIORITY = (1 << i) - 1;
            wire highest = (req_valid & HIGHER_PRIORITY) == 0;
            wire expected_accept = !reset && highest && req_valid[i];
            always @(posedge clk)
            begin
                begin : fixed_priority
                    assert (req_ready[i] == (!reset && highest));
                end
                begin : selected_payload
                    if (expected_accept)
                        assert ({ram_req_write, ram_req_addr, ram_req_data,
                                 ram_req_mask} ==
                                {req_write[i], req_addr[32 * i +: 32],
                                 req_data[32 * i +: 32], req_mask[4 * i +: 4]});
                end
                begin : previous_acceptance_owns_response
                    if (have_previous_cycle)
                        assert (rsp_valid[i] == (!reset && ram_rsp_valid &&
                                                 $past(expected_accept)));
                end
            end
        end
    endgenerate
endmodule
