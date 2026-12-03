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

    localparam [1 : 0] IDLE = 2'd0, OFFER = 2'd1, WAIT_RESPONSE = 2'd2,
                       HOLD_OUTPUT = 2'd3;

    reg [1 : 0] state;
    reg [31 : 0] fetch_pc, next_pc;
    reg [31 : 0] instruction;
    reg discard_response;

    assign req_valid = !reset && state == OFFER;
    assign req_addr = fetch_pc;
    wire request_accepted = req_valid && req_ready;

    assign out_valid = !reset && !redirect_valid && state == HOLD_OUTPUT;
    assign out_pc = fetch_pc;
    assign out_instruction = instruction;

    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= OFFER;
            fetch_pc <= RESET_PC;
            next_pc <= RESET_PC;
            instruction <= 32'b0;
            discard_response <= 1'b0;
        end
        else
        begin
            if (redirect_valid)
                next_pc <= redirect_pc;
            else if (request_accepted && !discard_response)
                next_pc <= fetch_pc + 32'd4;

            case (state)
                IDLE: begin
                    fetch_pc <= redirect_valid ? redirect_pc : next_pc;
                    state <= OFFER;
                end

                OFFER: begin
                    // Keep an offered request stable through a redirect.
                    if (redirect_valid)
                        discard_response <= 1'b1;
                    if (request_accepted)
                        state <= WAIT_RESPONSE;
                end

                WAIT_RESPONSE: begin
                    if (rsp_valid)
                    begin
                        discard_response <= 1'b0;
                        if (discard_response || redirect_valid)
                            state <= IDLE;
                        else
                        begin
                            instruction <= rsp_data;
                            state <= HOLD_OUTPUT;
                        end
                    end
                    else if (redirect_valid)
                        discard_response <= 1'b1;
                end

                HOLD_OUTPUT: begin
                    if (redirect_valid || out_ready)
                        state <= IDLE;
                end
            endcase
        end
    end
endmodule
