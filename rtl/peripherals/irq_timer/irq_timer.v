// Absolute cycle deadlines and externally acknowledged level sources.
module irq_timer
    #(parameter integer SOURCE_COUNT = 3)
    (input wire clk, reset,
     input wire [SOURCE_COUNT - 1 : 0] sources,
     output wire irq,
     input wire req_valid, req_write,
     input wire [2 : 0] req_word,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire req_ready, rsp_valid, rsp_fault,
     output reg [31 : 0] rsp_data);
`include "irq_timer_regs.vh"
    generate
        if (SOURCE_COUNT < 1 || SOURCE_COUNT > 31)
        begin : invalid_source_count
            unsupported_source_count invalid();
        end
    endgenerate
    localparam [63 : 0] DISABLED = 64'hffffffffffffffff;
    reg [63 : 0] count, deadline;
    reg [31 : 0] staged;
    reg [SOURCE_COUNT : 0] enabled;
    reg due, response, fault, interrupt;
    wire [SOURCE_COUNT : 0] pending = {sources, due};
    // Keep device comparators off the CPU stall and flush paths.
    // A one-cycle bus allows exactly one register before interrupt entry.
    assign irq = !reset && interrupt;
    assign req_ready = !reset;
    assign rsp_valid = !reset && response;
    assign rsp_fault = rsp_valid && fault;

    wire readable = req_word == COUNT_LO || req_word == COUNT_HI ||
                    req_word == PENDING || req_word == ENABLE;
    wire writable = req_word == COMPARE_LO || req_word == COMPARE_HI ||
                    req_word == ENABLE;
    wire legal = req_mask == 4'hf && (req_write ? writable : readable);
    wire store = req_valid && legal && req_write;
    always @(posedge clk)
    begin
        if (reset)
        begin
            count <= 0;
            deadline <= DISABLED;
            staged <= DISABLED[31 : 0];
            enabled <= 0;
            interrupt <= 0;
            due <= 0;
            response <= 0;
            fault <= 0;
            rsp_data <= 0;
        end
        else
        begin
            count <= count + 1'b1;
            interrupt <= |(pending & enabled);
            response <= req_valid;
            fault <= !legal;
            if (req_valid && legal && !req_write)
                case (req_word)
                    COUNT_LO:
                        rsp_data <= count[31 : 0];
                    COUNT_HI:
                        rsp_data <= count[63 : 32];
                    PENDING:
                        rsp_data <= {{(31 - SOURCE_COUNT){1'b0}}, pending};
                    default:
                        rsp_data <= {{(31 - SOURCE_COUNT){1'b0}}, enabled};
                endcase
            if (store && req_word == ENABLE)
                enabled <= req_data[SOURCE_COUNT : 0];
            if (store && req_word == COMPARE_LO)
                staged <= req_data;

            // Keep the compare off the CPU interrupt path. A commit
            // acknowledges the old deadline before its write response.
            if (store && req_word == COMPARE_HI)
            begin
                deadline <= {req_data, staged};
                due <= 0;
            end
            else
                due <= deadline != DISABLED && count >= deadline;
        end
    end
endmodule
