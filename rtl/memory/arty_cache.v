// Separate instruction and data caches in front of xc7_ddr3. Route only
// DDR accesses here. The low 28 address bits are the physical byte offset.
// Boot stores reach DDR before the processor jumps to the image. Executed
// code must stay immutable until the next cold reset.
//
// Both resets are synchronous in their own domains. Assert them together
// with the DDR controller and keep them asserted until both clocks run.
// The memory side can start before the CPU. A reset cancels all requests.
module arty_cache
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
    wire i_command, d_command, store, store_hit;
    wire [27 : 2] i_address, d_address;
    wire unused_i_write, unused_i_hit;
    reg [31 : 0] store_data;
    reg [3 : 0] store_mask;
    always @(posedge clk)
        if (d_valid && d_ready)
        begin
            store_data <= d_data;
            store_mask <= d_mask;
        end

    // A single stable command mailbox carries a whole line request or
    // one masked word store. The source holds all payload bits until the
    // reply returns. Constrain command paths to one mem_clk period on FPGA.
    reg launch, complete, pending, owner;
    reg [27 : 2] command_addr;
    reg command_d, command_write, command_update;
    reg [31 : 0] command_data;
    reg [3 : 0] command_mask;
    (* ASYNC_REG = "TRUE" *) reg [2 : 0] launch_sync;
    (* ASYNC_REG = "TRUE" *) reg [1 : 0] complete_sync;
    wire done = pending && complete_sync[1] == launch;
    // On ties the port that lost the preceding arbitration goes first.
    wire take_d = !pending && d_command && (!i_command || !owner);
    wire take_i = !pending && i_command && !take_d;
    always @(posedge clk)
    begin
        if (reset)
        begin
            pending <= 0;
            owner <= 0;
            launch <= 0;
            complete_sync <= 0;
        end
        else
        begin
            complete_sync <= {complete_sync[0], complete};
            if (done)
                pending <= 0;
            if (take_d || take_i)
            begin
                pending <= 1;
                owner <= take_d;
                launch <= !launch;
                command_addr <= take_d ? d_address : i_address;
                command_d <= take_d;
                command_write <= take_d && store;
                command_update <= store_hit;
                command_data <= store_data;
                command_mask <= store_mask;
            end
        end
    end

    // Once a mailbox arrives, offer all four read beats without waiting
    // for the preceding replies. Track returned beats independently so an
    // arbitrary stall pattern cannot shift the fill location.
    reg active, issuing, write, update_bank, target_d, last_reply;
    reg [23 : 2] line;
    reg [1 : 0] issued, returned;
    reg [15 : 0] mask;
    reg [31 : 0] data;
    assign req_valid = !mem_reset && issuing;
    assign req_addr = {line, issued};
    assign req_mask = mask;
    assign req_write = write;
    assign req_data = {4{data}};
    reg [127 : 0] fill_data;
    reg [23 : 0] fill_addr;
    reg [15 : 0] i_enable, d_enable;
    always @(posedge mem_clk)
    begin
        i_enable <= 0;
        d_enable <= 0;
        last_reply <= 0;
        if (mem_reset)
        begin
            active <= 0;
            issuing <= 0;
            complete <= 0;
            launch_sync <= 0;
        end
        else
        begin
            launch_sync <= {launch_sync[1 : 0], launch};
            if (!active && launch_sync[2] != complete)
            begin
                active <= 1;
                issuing <= 1;
                write <= command_write;
                update_bank <= command_update;
                target_d <= command_d;
                line <= command_addr[27 : 6];
                issued <= command_write ? command_addr[5 : 4] : 0;
                returned <= 0;
                data <= command_data;
                mask <= command_write ? ({12'b0, command_mask}
                                         << {command_addr[3 : 2], 2'b00})
                                      : 16'hffff;
            end
            if (issuing && req_ready)
            begin
                if (write || &issued)
                    issuing <= 0;
                else
                    issued <= issued + 1'b1;
            end
            if (active && rsp_valid)
            begin
                fill_addr <= {line, write ? issued : returned};
                fill_data <= write ? req_data : rsp_data;
                if (!target_d)
                    i_enable <= mask;
                else if (!write || update_bank)
                    d_enable <= mask;
                returned <= returned + 1'b1;
                last_reply <= write || &returned;
            end
            // Retire when the final registered beat writes the BRAM.
            if (last_reply)
            begin
                active <= 0;
                complete <= launch_sync[2];
            end
        end
    end

    arty_cache_bank #(.INDEX_BITS(I_INDEX_BITS),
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
                     .command_hit(unused_i_hit),
                     .grant(take_i),
                     .finish(done && !owner),
                     .mem_clk(mem_clk),
                     .fill_mask(i_enable),
                     .fill_addr(fill_addr),
                     .fill_data(fill_data));
    arty_cache_bank #(.INDEX_BITS(D_INDEX_BITS))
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
                 .command_hit(store_hit),
                 .grant(take_d),
                 .finish(done && owner),
                 .mem_clk(mem_clk),
                 .fill_mask(d_enable),
                 .fill_addr(fill_addr),
                 .fill_data(fill_data));
endmodule
