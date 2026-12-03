// Decoded integer operation interface. The core and attached unit share
// operation, lhs and rhs. Hold those inputs and issue_valid until issue_ready.
// ext_supported is the attached decoder's claim; tie it low on a base core.
// A unit captures operands on ext_valid && ext_ready and pulses ext_done once
// on a later cycle. Results and illegal indications are consumed immediately.
// Core and unit share synchronous reset, which cancels outstanding work.
module risc_doom_execute
    (input wire clk, reset,
     input wire issue_valid, select_ext,
     input wire [3 : 0] operation,
     input wire [31 : 0] lhs, rhs,
     output wire issue_ready,
     output wire result_valid, illegal,
     output wire [31 : 0] result,

     input wire ext_supported, ext_ready,
     output wire ext_valid,
     input wire ext_done,
     input wire [31 : 0] ext_result);
    wire [31 : 0] alu_result;
    wire alu_supported;
    risc_doom_alu alu(.operation(operation),
                      .lhs(lhs),
                      .rhs(rhs),
                      .result(alu_result),
                      .supported(alu_supported));

    reg waiting;
    wire idle = !reset && !waiting;
    wire dispatch_ext = select_ext && ext_supported;
    assign ext_valid = idle && issue_valid && dispatch_ext;
    assign issue_ready = idle && (!dispatch_ext || ext_ready);
    wire issued = issue_valid && issue_ready;
    assign illegal = issued && !(select_ext ? ext_supported : alu_supported);

    wire base_done = issued && !select_ext && alu_supported;
    wire extension_done = !reset && waiting && ext_done;
    assign result_valid = base_done || extension_done;
    assign result = waiting ? ext_result : alu_result;

    always @(posedge clk)
    begin
        if (reset)
            waiting <= 1'b0;
        else if (ext_valid && ext_ready)
            waiting <= 1'b1;
        else if (ext_done)
            waiting <= 1'b0;
    end
endmodule
