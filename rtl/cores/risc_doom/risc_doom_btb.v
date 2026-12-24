// Look up the next sequential instruction one cycle in advance. A taken
// prediction or redirect starts a new stream without a lookup for its first
// PC. Stalls hold both the PC and the registered prediction.
module risc_doom_btb
    #(parameter integer ENTRIES = 64)
    (input wire clk, reset, redirect, advance,
     input wire [31 : 2] pc,
     input wire train, taken,
     input wire [31 : 2] train_pc, train_target,
     output wire hit, predict_taken,
     output wire [31 : 2] target);
    localparam INDEX_BITS = $clog2(ENTRIES);
    localparam TAG_BITS = 30 - INDEX_BITS;
    localparam WIDTH = TAG_BITS + 31;
    wire [INDEX_BITS - 1 : 0] index = pc[INDEX_BITS + 1 : 2] + 1'b1;
    wire [INDEX_BITS - 1 : 0] write_index = train_pc[INDEX_BITS + 1 : 2];
    wire [TAG_BITS - 1 : 0] tag;
    wire direction;
    reg [ENTRIES - 1 : 0] valid;
    reg lookup_valid;
    assign hit = lookup_valid && tag == pc[31 : INDEX_BITS + 2];
    assign predict_taken = hit && direction;

    // Train only retired direct transfers. Read and write are independent.
    // A collision observes the old entry. EX checks even a stale prediction.
    risc_doom_btb_bank #(.INDEX_BITS(INDEX_BITS),
                         .WIDTH(WIDTH))
        bank(.clk(clk),
             .read(advance),
             .read_addr(index),
             .data({tag, direction, target}),
             .write(train),
             .write_addr(write_index),
             .entry({train_pc[31 : INDEX_BITS + 2], taken, train_target}));
    always @(posedge clk)
    begin
        if (reset)
            valid <= 0;
        else if (train)
            valid[write_index] <= 1;
        if (reset || redirect)
            lookup_valid <= 0;
        else if (advance)
            lookup_valid <= !predict_taken && valid[index];
    end
endmodule

module risc_doom_btb_bank
    #(parameter integer INDEX_BITS = 6, WIDTH = 55)
    (input wire clk, read, write,
     input wire [INDEX_BITS - 1 : 0] read_addr, write_addr,
     input wire [WIDTH - 1 : 0] entry,
     output reg [WIDTH - 1 : 0] data);
    reg [WIDTH - 1 : 0] words[0 : (1 << INDEX_BITS) - 1];
    always @(posedge clk)
    begin
        if (read)
            data <= words[read_addr];
        if (write)
            words[write_addr] <= entry;
    end
endmodule
