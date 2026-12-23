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
     output wire command, command_write, command_hit,
     output wire [27 : 2] command_addr,
     input wire grant, finish,
     input wire mem_clk,
     input wire [15 : 0] fill_mask,
     input wire [23 : 0] fill_addr,
     input wire [127 : 0] fill_data);
    localparam [2 : 0] CLEAR = 0, IDLE = 1, LOOKUP = 2, OFFER = 3,
                       WAIT_FILL = 4, RETRY = 5, REPLAY = 6;
    localparam TAG_BITS = 22 - INDEX_BITS;
    reg [2 : 0] state;
    reg [INDEX_BITS - 1 : 0] clear_index;
    reg [27 : 2] address, younger_addr;
    reg younger, store, store_hit, response;

    // Accept one younger instruction during lookup, even on a miss. The
    // data port serializes accesses. Neither tag comparison nor a reply
    // can grant a request or drive a RAM enable on the same edge.
    assign ready =
               !reset && (state == IDLE || (READ_ONLY != 0 && state == LOOKUP));
    wire accept = ready && valid;
    wire retry = state == RETRY;
    wire replay = state == REPLAY;
    wire lookup = accept || retry || replay;
    wire [INDEX_BITS + 5 : 4] lookup_addr =
                                  retry    ? address[INDEX_BITS + 5 : 4]
                                  : replay ? younger_addr[INDEX_BITS + 5 : 4]
                                           : addr[INDEX_BITS + 5 : 4];
    wire [INDEX_BITS - 1 : 0] index = address[INDEX_BITS + 5 : 6];
    wire [INDEX_BITS - 1 : 0] read_index = lookup_addr[INDEX_BITS + 5 : 6];
    wire install = state == WAIT_FILL && finish && !store;
    wire [TAG_BITS - 1 : 0] tag = address[27 : INDEX_BITS + 6];
    reg [TAG_BITS : 0] tags[0 : (1 << INDEX_BITS) - 1];
    reg [TAG_BITS : 0] entry;
    wire hit = entry == {1'b1, tag};
    always @(posedge clk)
    begin
        if (state == CLEAR)
            tags[clear_index] <= 0;
        else if (install)
            tags[index] <= {1'b1, tag};
        else if (lookup)
            entry <= tags[read_index];
    end

    // One byte-enable per lane for write-through stores hitting the D bank.
    // Both clocks touch only the RAM itself. Handshakes protect ownership.
    wire [INDEX_BITS + 1 : 0] read_beat = lookup_addr[INDEX_BITS + 5 : 4];
    wire [INDEX_BITS + 1 : 0] write_beat = fill_addr[INDEX_BITS + 1 : 0];
    wire unused_upper = |fill_addr[23 : INDEX_BITS + 2];
    wire [127 : 0] beat;
    genvar lane;
    generate
        for (lane = 0; lane < 16; lane = lane + 1)
        begin : bytes
            reg [7 : 0] data[0 : (1 << (INDEX_BITS + 2)) - 1];
            reg [7 : 0] value;
            always @(posedge mem_clk)
                if (fill_mask[lane])
                    data[write_beat] <= fill_data[lane * 8 +: 8];
            always @(posedge clk)
                if (lookup)
                    value <= data[read_beat];
            assign beat[lane * 8 +: 8] = value;
        end
    endgenerate

    assign command = !reset && state == OFFER;
    assign command_addr = address;
    assign command_write = store;
    assign command_hit = store_hit;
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
                    if (state == LOOKUP && (store || !hit))
                    begin
                        store_hit <= hit;
                        state <= OFFER;
                        younger <= accept;
                        if (accept)
                            younger_addr <= addr;
                    end
                    else
                    begin
                        response <= state == LOOKUP;
                        if (accept)
                        begin
                            address <= addr;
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
                    begin
                        response <= store;
                        state <= store ? IDLE : RETRY;
                    end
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
