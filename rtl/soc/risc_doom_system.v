// The CPU always sees the same ordered fetch and data ports. An adapter
// chooses which PC and held address to decode and owns all response timing.
// Slot 0 is the least significant word of BASES and MASKS. Configuration
// rejects overlapping windows before elaboration.
module risc_doom_system
    #(parameter integer SLOTS = 1,
      parameter [SLOTS * 32 - 1 : 0] BASES = 0, MASKS = 0,
      parameter [SLOTS - 1 : 0] ENABLED = 0, NO_FAULT = 0,
      parameter [31 : 0] RESET_PC = 0, RESET_TRAP_VECTOR = 32'h100)
    (input wire clk, reset, irq,
     output wire fetch,
     input wire fetch_ready,
     output wire [31 : 0] fetch_address,
     input wire instruction_valid,
     input wire [31 : 0] instruction,
     output wire request, store,
     input wire ready,
     output wire [31 : 0] data_address, store_data,
     output wire [3 : 0] store_mask,
     input wire response, fault,
     input wire [31 : 0] load,
     input wire [31 : 0] pc, held_address,
     input wire [SLOTS - 1 : 0] permitted,
     output wire [SLOTS - 1 : 0] code, live, held,
     output wire retire_valid, halted,
     output wire [31 : 0] retire_pc);

    function [SLOTS - 1 : 0] decode;
        input [31 : 0] address;
        integer slot;
        begin
            for (slot = 0; slot < SLOTS; slot = slot + 1)
                decode[slot] =
                    ENABLED[slot] && (address & MASKS[slot * 32 +: 32]) ==
                                         BASES[slot * 32 +: 32];
        end
    endfunction
    assign code = decode(pc);
    assign live = decode(data_address);
    assign held = decode(held_address);

    // Alignment is checked in the LSU. Only the selected endpoint can
    // promise success. A dynamic permission qualifies this request alone.
    wire can_fault = !(|(live & (NO_FAULT | permitted)));
    risc_doom_core #(.RESET_PC(RESET_PC),
                     .RESET_TRAP_VECTOR(RESET_TRAP_VECTOR))
        core(.clk(clk),
             .reset(reset),
             .irq_external(irq),
             .imem_req_valid(fetch),
             .imem_req_ready(fetch_ready),
             .imem_req_addr(fetch_address),
             .imem_rsp_valid(instruction_valid),
             .imem_rsp_data(instruction),
             .dmem_req_valid(request),
             .dmem_req_ready(ready),
             .dmem_req_addr(data_address),
             .dmem_req_write(store),
             .dmem_req_mask(store_mask),
             .dmem_req_data(store_data),
             .dmem_req_can_fault(can_fault),
             .dmem_rsp_valid(response),
             .dmem_rsp_fault(fault),
             .dmem_rsp_data(load),
             .retire_valid(retire_valid),
             .retire_pc(retire_pc),
             .wb_write(),
             .wb_rd(),
             .wb_data(),
             .halted(halted));
endmodule
