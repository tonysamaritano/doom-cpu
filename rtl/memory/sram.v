// Single-port synchronous data RAM. Accepts one access per clock and returns
// its read data or write acknowledgement on the following edge. Reset cancels
// replies and preserves storage.
module sram
    #(parameter integer WORDS = 4096)
    (input wire clk, reset, req_valid, req_write,
     input wire [$clog2(WORDS) - 1 : 0] word_address,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire rsp_valid,
     output wire [31 : 0] rsp_data);
    reg pending;
    always @(posedge clk)
        pending <= !reset && req_valid;
    assign rsp_valid = !reset && pending;

    genvar lane;
    generate
        for (lane = 0; lane < 4; lane = lane + 1)
        begin : byte_lane
            reg [7 : 0] mem[0 : WORDS - 1];
            reg [7 : 0] value;
            always @(posedge clk)
            begin
                if (!reset && req_valid && req_mask[lane])
                begin
                    if (req_write)
                        mem[word_address] <= req_data[8 * lane +: 8];
                    else
                        value <= mem[word_address];
                end
            end
            assign rsp_data[8 * lane +: 8] = value;
        end
    endgenerate
endmodule
