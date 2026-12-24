// Direct-mapped cache of 64-byte lines. Tags and hit decisions are local
// to clk. The backing controller fills a line in four 128-bit writes on
// mem_clk. During those writes the CPU port of this bank is idle. Finish
// must cross back to clk before publishing a tag or retrying a read.
module arty_cache_bank
    #(parameter integer INDEX_BITS = 10, READ_ONLY = 0)
    (input wire clk, reset,
     input wire valid, write,
     output wire ready,
     input wire [27 : 2] addr,
     output reg [31 : 0] rsp_data,
     output wire rsp_valid, miss,
     output wire command, command_write,
     input wire [31 : 0] store_data,
     input wire [3 : 0] store_mask,
     output wire [27 : 2] command_addr,
     input wire grant, finish,
     input wire mem_clk,
     input wire fill,
     input wire [23 : 0] fill_addr,
     input wire [127 : 0] fill_data);
    localparam [2 : 0] CLEAR = 0, IDLE = 1, LOOKUP = 2, OFFER = 3,
                       WAIT_FILL = 4, RETRY = 5, REPLAY = 6, UPDATE = 7;
    localparam TAG_BITS = 22 - INDEX_BITS;
    reg [2 : 0] state;
    reg [INDEX_BITS - 1 : 0] clear_index;
    reg [27 : 2] address, younger_addr;
    reg younger, store, response;

    // Accept one younger instruction during lookup, even on a miss. The
    // data port serializes accesses. Neither tag comparison nor a reply
    // can grant a request or drive a RAM enable on the same edge.
    assign ready =
               !reset && (state == IDLE || (READ_ONLY != 0 && state == LOOKUP));
    wire accept = ready && valid;
    wire retry = state == RETRY;
    wire update = READ_ONLY == 0 && state == UPDATE;
    wire replay = state == REPLAY;
    // When idle the D bank can sample the address and RAM before valid
    // settles. Only an accepted request advances to LOOKUP.
    wire sample = READ_ONLY != 0 ? accept : ready;
    wire lookup = sample || retry || replay;
    wire [INDEX_BITS + 5 : 4] lookup_addr =
                                  (retry || update)
                                      ? address[INDEX_BITS + 5 : 4]
                                  : replay ? younger_addr[INDEX_BITS + 5 : 4]
                                           : addr[INDEX_BITS + 5 : 4];
    wire [INDEX_BITS - 1 : 0] index = address[INDEX_BITS + 5 : 6];
    wire [INDEX_BITS - 1 : 0] read_index = lookup_addr[INDEX_BITS + 5 : 6];
    wire install = state == WAIT_FILL && finish;
    wire [TAG_BITS - 1 : 0] tag = address[27 : INDEX_BITS + 6];
    wire clearing = state == CLEAR;
    wire [TAG_BITS : 0] entry;
    wire hit = entry == {1'b1, tag};
    arty_cache_tags #(.INDEX_BITS(INDEX_BITS))
        tags(.clk(clk),
             .read(lookup),
             .write(clearing || install),
             .addr(clearing  ? clear_index
                   : install ? index
                             : read_index),
             .data(clearing ? {(TAG_BITS + 1){1'b0}} : {1'b1, tag}),
             .value(entry));

    // One byte-enable per lane for write-through stores hitting the D bank.
    // Both clocks touch only the RAM itself. Handshakes protect ownership.
    wire [INDEX_BITS + 1 : 0] cpu_beat = lookup_addr[INDEX_BITS + 5 : 4];
    wire [INDEX_BITS + 1 : 0] write_beat = fill_addr[INDEX_BITS + 1 : 0];
    wire unused_upper = |fill_addr[23 : INDEX_BITS + 2];
    wire [127 : 0] beat;
    genvar lane;
    generate
        for (lane = 0; lane < 16; lane = lane + 1)
        begin : bytes
            wire selected =
                     address[3 : 2] == lane[3 : 2] && store_mask[lane % 4];
            arty_cache_lane #(.INDEX_BITS(INDEX_BITS))
                ram(.clk(clk),
                    .read(lookup),
                    .write(update && selected),
                    .addr(cpu_beat),
                    .data(store_data[(lane % 4) * 8 +: 8]),
                    .value(beat[lane * 8 +: 8]),
                    .mem_clk(mem_clk),
                    .fill(fill),
                    .fill_addr(write_beat),
                    .fill_data(fill_data[lane * 8 +: 8]));
        end
    endgenerate

    assign command = !reset && (state == OFFER || (state == LOOKUP && store));
    assign command_addr = address;
    assign command_write = store;
    assign miss = command && grant && !store;
    assign rsp_valid = !reset && response;

    always @(posedge clk)
    begin
        rsp_data <= beat[address[3 : 2] * 32 +: 32];
        response <= 0;
        if (reset)
        begin
            state <= CLEAR;
            clear_index <= 0;
            younger <= 0;
            store <= 0;
        end
        else
            case (state)
                CLEAR: begin
                    clear_index <= clear_index + 1'b1;
                    if (&clear_index)
                        state <= IDLE;
                end
                IDLE, LOOKUP: begin
                    // A store completes once queued. A hit reserves the CPU
                    // port for one more clock before the next lookup.
                    if (state == LOOKUP && store)
                    begin
                        if (grant)
                        begin
                            response <= 1;
                            state <= hit ? UPDATE : IDLE;
                        end
                    end
                    else if (state == LOOKUP && !hit)
                    begin
                        state <= OFFER;
                        younger <= accept;
                        if (accept)
                            younger_addr <= addr;
                    end
                    else
                    begin
                        response <= state == LOOKUP;
                        if (sample)
                            address <= addr;
                        if (accept)
                        begin
                            store <= READ_ONLY == 0 && write;
                            state <= LOOKUP;
                        end
                        else
                            state <= IDLE;
                    end
                end
                OFFER:
                    if (grant)
                        state <= WAIT_FILL;
                WAIT_FILL:
                    if (finish)
                        state <= RETRY;
                UPDATE:
                    state <= IDLE;
                RETRY:
                    state <= REPLAY;
                REPLAY: begin
                    response <= 1;
                    if (younger)
                        address <= younger_addr;
                    state <= younger ? LOOKUP : IDLE;
                end
                default:
                    state <= CLEAR;
            endcase
    end
endmodule
