// One registered word per enabled edge. The build supplies the image.
module cached_boot_rom
    (input wire clk, read,
     input wire [11 : 0] address,
     output reg [31 : 0] data);
    reg [31 : 0] boot[0 : 4095];
    // Yosys defines BLACKBOX while reading endpoint ports for proofs.
`ifndef BLACKBOX
    initial
        $readmemh("boot.mem", boot);
`endif
    always @(posedge clk)
        if (read)
            data <= boot[address];
endmodule
