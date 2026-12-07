// Instruction memory accepts a read on req_valid && req_ready and pulses
// rsp_valid once on a later cycle. Both sides share synchronous reset, which
// cancels any outstanding read. RESET_PC and redirect_pc are word aligned.
module risc_doom_fetch
    #(parameter [31 : 0] RESET_PC = 32'h0000_0000)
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

    reg [31 : 0] next_pc, held_pc, packet_pc, buffered_instruction;
    reg held_offer, stale_offer, pending, stale_response, buffered;

    wire arrived = pending && rsp_valid && !stale_response;
    wire available = buffered || arrived;
    assign out_valid = !reset && !redirect_valid && available;
    assign out_pc = packet_pc;
    assign out_instruction = buffered ? buffered_instruction : rsp_data;

    // Reuse the request slot on the response edge. A redirect frees the
    // output slot even when decode cannot consume the previous word.
    assign req_valid =
               !reset &&
               (held_offer || ((!pending || rsp_valid) &&
                               (redirect_valid || !available || out_ready)));
    assign req_addr =
               held_offer ? held_pc : (redirect_valid ? redirect_pc : next_pc);
    wire accepted = req_valid && req_ready;
    // A redirect invalidates an older held offer even if its PC matches.
    wire discard_offer = held_offer && (stale_offer || redirect_valid);

    always @(posedge clk)
    begin
        if (reset)
        begin
            next_pc <= RESET_PC;
            held_offer <= 0;
            stale_offer <= 0;
            pending <= 0;
            stale_response <= 0;
            buffered <= 0;
        end
        else
        begin
            if (accepted && !discard_offer)
                next_pc <= req_addr + 4;
            else if (redirect_valid)
                next_pc <= redirect_pc;

            held_offer <= req_valid && !req_ready;
            if (req_valid && !req_ready)
                held_pc <= req_addr;
            stale_offer <= req_valid && !req_ready && discard_offer;

            if (accepted)
            begin
                packet_pc <= req_addr;
                pending <= 1;
                stale_response <= discard_offer;
            end
            else if (rsp_valid)
                pending <= 0;
            else if (redirect_valid)
                stale_response <= 1;

            buffered <= available && !out_ready && !redirect_valid;
            if (arrived && !out_ready)
                buffered_instruction <= rsp_data;
        end
    end
`ifdef RISC_DOOM_FETCH_FORMAL
`include "fetch_properties.svh"
`endif
endmodule
