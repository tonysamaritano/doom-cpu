module risc_doom_regfile
    (input wire clk, write_enable,
     input wire [4 : 0] rs1, rs2, rd,
     input wire [31 : 0] write_data,
     output wire [31 : 0] lhs, rhs);

    reg [31 : 0] registers[1 : 31];

    assign lhs = rs1 == 0 ? 32'b0 : registers[rs1];
    assign rhs = rs2 == 0 ? 32'b0 : registers[rs2];

    always @(posedge clk)
    begin
        if (write_enable && rd != 0)
            registers[rd] <= write_data;
    end
endmodule
