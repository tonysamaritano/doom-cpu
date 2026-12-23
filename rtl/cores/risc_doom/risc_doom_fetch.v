// Reserve space for each accepted read until it is consumed or discarded.
// Requests and responses are ordered. A redirect invalidates the old stream,
// including any unaccepted offer that must stay stable on the address bus.
module risc_doom_fetch
    #(parameter [31 : 0] RESET_PC = 32'h0000_0000,
      parameter integer REDIRECT_OFFER = 1, PIPELINED = 1, DEPTH = 2)
    (input wire clk, reset,
     input wire redirect_valid,
     input wire [31 : 0] redirect_pc,
     output wire req_valid,
     input wire req_ready,
     output wire [31 : 0] req_addr,
     input wire rsp_valid,
     input wire [31 : 0] rsp_data,
     output wire out_valid,
     input wire out_ready,
     output wire [31 : 0] out_pc, out_instruction);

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
    wire [COUNT_BITS - 1 : 0] reserved = pending + buffered;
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
    assign out_pc = delivery_pc;
    wire consume = out_valid && out_ready;
    wire pop = buffered != 0 && consume;

    generate
        if (PIPELINED == 0)
        begin : serial
            reg idle;
            assign new_offer = available && !idle;
            assign out_valid = !reset && !redirect_valid && buffered != 0;
            assign out_instruction = words[head];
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
            assign out_valid =
                       !reset && !redirect_valid && (buffered != 0 || fresh);
            assign out_instruction = buffered != 0 ? words[head] : rsp_data;
            assign push = fresh && !redirect_valid &&
                          (buffered != 0 || !out_ready);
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
                next_pc <= req_addr + 4;
            else if (redirect_valid)
                next_pc <= redirect_pc;
            if (redirect_valid)
                delivery_pc <= redirect_pc;
            else if (consume)
                delivery_pc <= delivery_pc + 4;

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
