// Independent active-high inputs. Tie unused pins low at the SoC boundary.
module input_levels
    (input wire clk, reset,
     input wire [31 : 0] pins,
     input wire req_valid, req_write,
     input wire [3 : 0] req_mask,
     output wire req_ready, rsp_valid, rsp_fault,
     output reg [31 : 0] rsp_data);
    (* async_reg = "true" *) reg [31 : 0] meta, levels;
    reg response, fault;
    assign req_ready = !reset;
    assign rsp_valid = !reset && response;
    assign rsp_fault = rsp_valid && fault;

    always @(posedge clk)
    begin
        if (reset)
        begin
            meta <= 0;
            levels <= 0;
            response <= 0;
            fault <= 0;
            rsp_data <= 0;
        end
        else
        begin
            meta <= pins;
            levels <= meta;
            response <= req_valid;
            fault <= req_write || req_mask != 4'hf;
            rsp_data <= levels;
        end
    end
endmodule
