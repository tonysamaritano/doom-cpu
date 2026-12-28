// Separate instruction and data caches in front of xc7_ddr3. Route only
// DDR accesses here. The low 28 address bits are the physical byte offset.
// Cold instruction refills queue behind boot stores. Executed code must
// stay immutable until the next cold reset.
//
// Both resets are synchronous in their own domains. Assert them together
// with the DDR controller and keep them asserted until both clocks run.
// The memory side can start before the CPU. A reset cancels all requests.
module line_cache
    #(parameter integer I_INDEX_BITS = 10, D_INDEX_BITS = 9)
    (input wire clk, reset, mem_clk, mem_reset,
     input wire i_valid,
     output wire i_ready,
     input wire [31 : 0] i_addr,
     output wire i_rsp_valid,
     output wire [31 : 0] i_rsp_data,
     input wire d_valid, d_write,
     output wire d_ready,
     input wire [31 : 0] d_addr, d_data,
     input wire [3 : 0] d_mask,
     output wire d_rsp_valid,
     output wire [31 : 0] d_rsp_data,
     output wire i_miss, d_miss,
     output wire req_valid, req_write,
     input wire req_ready,
     output wire [23 : 0] req_addr,
     output wire [15 : 0] req_mask,
     output wire [127 : 0] req_data,
     input wire rsp_valid,
     input wire [127 : 0] rsp_data);
    wire unused_addr =
             |{i_addr[31 : 28], d_addr[31 : 28], i_addr[1 : 0], d_addr[1 : 0]};
    wire i_command, d_command, store;
    wire [27 : 2] i_address, d_address;
    wire unused_i_write;
    reg [31 : 0] store_data;
    reg [3 : 0] store_mask;
    always @(posedge clk)
        if (d_valid && d_ready)
        begin
            store_data <= d_data;
            store_mask <= d_mask;
        end

    // Both banks share one ordered stream. A store may post while the
    // instruction bank waits for a fill. Only one refill owns the return
    // path at a time. An older offer keeps priority through a full FIFO.
    // The data bank wins a new tie, so a waiting store stays ahead of
    // a subsequent instruction miss even while the queue is stalled.
    wire space, complete;
    reg pending, owner, older_i, observed;
    (* ASYNC_REG = "TRUE" *) reg [1 : 0] complete_sync;
    wire done = pending && complete_sync[1] != observed;
    wire offer_i = i_command && !pending;
    wire offer_d = d_command && (!pending || store);
    wire take_d = space && offer_d && (!offer_i || !older_i);
    wire take_i = space && offer_i && !take_d;
    wire post = take_d && store;
    wire [27 : 2] selected_addr = take_d ? d_address : i_address;
    always @(posedge clk)
    begin
        if (reset)
        begin
            pending <= 0;
            owner <= 0;
            older_i <= 0;
            observed <= 0;
            complete_sync <= 0;
        end
        else
        begin
            complete_sync <= {complete_sync[0], complete};
            if (done)
            begin
                pending <= 0;
                observed <= complete_sync[1];
            end
            if (!i_command || take_i)
                older_i <= 0;
            else if (!d_command || take_d)
                older_i <= 1;
            if (take_i || (take_d && !post))
            begin
                pending <= 1;
                owner <= take_d;
            end
        end
    end

    wire valid, ready, write, operand;
    wire [27 : 2] addr;
    wire [31 : 0] data;
    wire [3 : 0] mask;
    async_fifo #(.WIDTH(64),
                 .ADDR_BITS(4))
        commands(.wr_clk(clk),
                 .wr_reset(reset),
                 .wr_valid(take_d || take_i),
                 .wr_ready(space),
                 .wr_data(
                     {post, take_d, selected_addr, store_mask, store_data}),
                 .rd_clk(mem_clk),
                 .rd_reset(mem_reset),
                 .rd_valid(valid),
                 .rd_ready(ready),
                 .rd_data({write, operand, addr, mask, data}));

    wire [127 : 0] fill_data;
    wire [23 : 0] fill_addr;
    wire i_fill, d_fill;
    line_cache_bridge ddr(.clk(mem_clk),
                          .reset(mem_reset),
                          .valid(valid),
                          .ready(ready),
                          .store(write),
                          .operand(operand),
                          .addr(addr),
                          .data(data),
                          .mask(mask),
                          .req_valid(req_valid),
                          .req_ready(req_ready),
                          .req_write(req_write),
                          .req_addr(req_addr),
                          .req_data(req_data),
                          .req_mask(req_mask),
                          .rsp_valid(rsp_valid),
                          .rsp_data(rsp_data),
                          .i_fill(i_fill),
                          .d_fill(d_fill),
                          .fill_addr(fill_addr),
                          .fill_data(fill_data),
                          .complete(complete));

    line_cache_bank #(.INDEX_BITS(I_INDEX_BITS),
                      .READ_ONLY(1))
        instructions(.clk(clk),
                     .reset(reset),
                     .valid(i_valid),
                     .write(1'b0),
                     .ready(i_ready),
                     .addr(i_addr[27 : 2]),
                     .rsp_data(i_rsp_data),
                     .rsp_valid(i_rsp_valid),
                     .miss(i_miss),
                     .command(i_command),
                     .command_addr(i_address),
                     .command_write(unused_i_write),
                     .store_data(32'b0),
                     .store_mask(4'b0),
                     .grant(take_i),
                     .finish(done && !owner),
                     .mem_clk(mem_clk),
                     .fill(i_fill),
                     .fill_addr(fill_addr),
                     .fill_data(fill_data));
    line_cache_bank #(.INDEX_BITS(D_INDEX_BITS))
        operands(.clk(clk),
                 .reset(reset),
                 .valid(d_valid),
                 .write(d_write),
                 .ready(d_ready),
                 .addr(d_addr[27 : 2]),
                 .rsp_data(d_rsp_data),
                 .rsp_valid(d_rsp_valid),
                 .miss(d_miss),
                 .command(d_command),
                 .command_addr(d_address),
                 .command_write(store),
                 .store_data(store_data),
                 .store_mask(store_mask),
                 .grant(take_d),
                 .finish(done && owner),
                 .mem_clk(mem_clk),
                 .fill(d_fill),
                 .fill_addr(fill_addr),
                 .fill_data(fill_data));
endmodule
