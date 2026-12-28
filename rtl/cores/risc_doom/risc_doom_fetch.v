// Reserve space for each accepted read until it is consumed or discarded.
// Requests and responses are ordered. A redirect invalidates the old stream,
// including any unaccepted offer that must stay stable on the address bus.
module risc_doom_fetch
    #(parameter [31 : 0] RESET_PC = 32'h0000_0000,
      parameter integer REDIRECT_OFFER = 1, PIPELINED = 1, DEPTH = 2,
      parameter PREDICTION = 0, SKID = 0)
    (input wire clk, reset,
     input wire redirect_valid,
     input wire [31 : 0] redirect_pc,
     input wire lookup_hit, lookup_taken,
     input wire [31 : 2] lookup_target,
     output wire [31 : 2] lookup_pc,
     output wire lookup_advance,
     output wire req_valid,
     input wire req_ready,
     output wire [31 : 0] req_addr,
     input wire rsp_valid,
     input wire [31 : 0] rsp_data,
     output wire out_valid,
     input wire out_ready,
     output wire out_hit, out_taken,
     output wire [31 : 0] out_pc, out_instruction, out_next);

    reg [31 : 0] next_pc, delivery_pc, held_pc;
    reg held_offer, stale_offer;
    // Depth limits accepted requests. Round only the storage up to a power
    // of two so both pointers wrap naturally, including at depths 3 and 5.
    localparam integer COUNT_BITS = $clog2(DEPTH + 1);
    localparam integer PTR_BITS = $clog2(DEPTH);
    localparam [COUNT_BITS - 1 : 0] CAPACITY = PIPELINED != 0
                                                   ? DEPTH[COUNT_BITS - 1 : 0]
                                                   : 1;
    reg [COUNT_BITS - 1 : 0] pending, stale, buffered;
    reg [31 : 0] words[0 : (1 << PTR_BITS) - 1];
    reg [PTR_BITS - 1 : 0] head, tail;

    // Only registered occupancy grants new offers. In particular, neither
    // decode readiness nor a returning instruction is on the request path.
    wire held;
    wire [COUNT_BITS - 1 : 0] reserved;
    wire available = redirect_valid ? REDIRECT_OFFER != 0 && pending < CAPACITY
                                    : reserved < CAPACITY;
    wire new_offer, push;
    assign req_valid = !reset && (held_offer || new_offer);
    assign req_addr =
               held_offer ? held_pc : (redirect_valid ? redirect_pc : next_pc);
    wire accepted = req_valid && req_ready;
    wire discard_offer = held_offer && (stale_offer || redirect_valid);
    wire response = pending != 0 && rsp_valid;
    wire fresh = response && stale == 0;
    wire raw_valid, raw_hit, raw_taken;
    wire [31 : 0] raw_instruction, raw_next;
    wire raw_ready;
    wire consume = raw_valid && raw_ready;
    wire pop = buffered != 0 && consume;

    // A lookup describes next_pc, never a same-edge redirect. Freeze its
    // successor at request acceptance. A later update cannot change the PC
    // stream while memory or decode is stalled.
    assign lookup_pc = next_pc[31 : 2];
    assign lookup_advance = accepted && !discard_offer;
    wire prediction_hit, prediction_taken;
    wire [31 : 0] predicted_next;
    generate
        if (PREDICTION != 0)
        begin : with_btb
            assign prediction_hit = !redirect_valid && lookup_hit;
            assign prediction_taken = prediction_hit && lookup_taken;
            assign predicted_next =
                       prediction_taken ? {lookup_target, 2'b00} : req_addr + 4;
            // Metadata covers outstanding and buffered words together.
            // Stale responses have no slot and never advance head.
            // The successor is always word aligned.
            reg [31 : 0] predictions[0 : (1 << PTR_BITS) - 1];
            reg [PTR_BITS - 1 : 0] prediction_tail;
            wire [PTR_BITS - 1 : 0] slot = redirect_valid ? 0 : prediction_tail;
            assign {raw_hit, raw_taken, raw_next} = {predictions[head], 2'b00};
            always @(posedge clk)
            begin
                if (reset)
                    prediction_tail <= 0;
                else if (lookup_advance)
                begin
                    predictions[slot] <= {prediction_hit, prediction_taken,
                                          predicted_next[31 : 2]};
                    prediction_tail <= slot + 1'b1;
                end
                else if (redirect_valid)
                    prediction_tail <= 0;
            end
        end
        else
        begin : sequential
            assign prediction_hit = 0;
            assign prediction_taken = 0;
            assign predicted_next = req_addr + 4;
            assign raw_hit = 0;
            assign raw_taken = 0;
            assign raw_next = delivery_pc + 4;
        end
    endgenerate

    generate
        if (PIPELINED == 0)
        begin : serial
            reg idle;
            assign new_offer = available && !idle;
            assign raw_valid = !reset && !redirect_valid && buffered != 0;
            assign raw_instruction = words[head];
            assign push = fresh && !redirect_valid;
            // Every good response is buffered and the next offer has
            // one idle cycle after consuming or discarding the old word.
            always @(posedge clk)
                idle <=
                    !reset && ((buffered != 0 && (consume || redirect_valid)) ||
                               (response && (!fresh || redirect_valid)));
        end
        else
        begin : pipelined
            assign new_offer = available;
            assign raw_valid =
                       !reset && !redirect_valid && (buffered != 0 || fresh);
            assign raw_instruction = buffered != 0 ? words[head] : rsp_data;
            wire must_buffer = buffered != 0 || !raw_ready;
            assign push = fresh && !redirect_valid && must_buffer;
        end
    endgenerate

    // The slot absorbs one stalled packet. Its credit stays reserved until
    // decode takes it. The queue can advance whenever the slot was empty,
    // independent of decode readiness. Never replace a held word on drain.
    generate
        if (SKID != 0 && PIPELINED == 0)
        begin : invalid_skid
            skid_requires_pipelined_fetch invalid();
        end
        if (SKID != 0)
        begin : skid
            reg full, saved_hit, saved_taken;
            reg [31 : 0] saved_pc, saved_instruction, saved_next;
            always @(posedge clk)
            begin
                if (reset || redirect_valid)
                    full <= 0;
                else
                    full <= !out_ready && (full || raw_valid);
                if (!full)
                begin
                    saved_pc <= delivery_pc;
                    saved_instruction <= raw_instruction;
                    saved_hit <= raw_hit;
                    saved_taken <= raw_taken;
                    saved_next <= raw_next;
                end
            end
            assign raw_ready = !full;
            assign held = full;
            assign reserved = pending + buffered + held;
            assign out_valid = !reset && !redirect_valid && (full || raw_valid);
            assign out_pc = full ? saved_pc : delivery_pc;
            assign out_instruction = full ? saved_instruction : raw_instruction;
            assign out_hit = full ? saved_hit : raw_hit;
            assign out_taken = full ? saved_taken : raw_taken;
            assign out_next = full ? saved_next : raw_next;
        end
        else
        begin : direct
            assign raw_ready = out_ready;
            assign held = 0;
            assign reserved = pending + buffered;
            assign out_valid = raw_valid;
            assign out_pc = delivery_pc;
            assign out_instruction = raw_instruction;
            assign out_hit = raw_hit;
            assign out_taken = raw_taken;
            assign out_next = raw_next;
        end
    endgenerate

    always @(posedge clk)
    begin
        if (reset)
        begin
            next_pc <= RESET_PC;
            delivery_pc <= RESET_PC;
            held_offer <= 0;
            stale_offer <= 0;
            pending <= 0;
            stale <= 0;
            buffered <= 0;
            head <= 0;
            tail <= 0;
        end
        else
        begin
            if (accepted && !discard_offer)
                next_pc <= predicted_next;
            else if (redirect_valid)
                next_pc <= redirect_pc;
            if (redirect_valid)
                delivery_pc <= redirect_pc;
            else if (consume)
                delivery_pc <= raw_next;

            held_offer <= req_valid && !req_ready;
            if (req_valid && !req_ready)
                held_pc <= req_addr;
            stale_offer <= req_valid && !req_ready && discard_offer;

            pending <= pending + accepted - response;
            // Stale requests always form a prefix: no target request can
            // overtake an older held offer or an outstanding transaction.
            if (redirect_valid)
                stale <= pending - response + (accepted && discard_offer);
            else
                stale <= stale - (response && stale != 0) +
                         (accepted && discard_offer);

            if (redirect_valid)
                buffered <= 0;
            else
                buffered <= buffered + push - pop;
            // Every response is captured independently of decode readiness.
            // Bypassed words advance both pointers, leaving the FIFO empty.
            if (fresh)
                words[tail] <= rsp_data;
            if (redirect_valid)
            begin
                head <= 0;
                tail <= 0;
            end
            else
            begin
                if (consume)
                    head <= head + 1'b1;
                if (fresh)
                    tail <= tail + 1'b1;
            end
        end
    end
`ifdef RISC_DOOM_FETCH_FORMAL
`include "fetch_properties.svh"
`endif
endmodule
