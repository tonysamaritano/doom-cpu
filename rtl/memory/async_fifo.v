// Ordered, first-word fall-through FIFO with 2**ADDR_BITS entries.
// Assert both synchronous resets together through an edge of each clock.
// Reset discards all entries. Either domain may leave reset first.
module async_fifo
    #(parameter integer WIDTH = 32, ADDR_BITS = 3)
    (input wire wr_clk, wr_reset, wr_valid,
     output wire wr_ready,
     input wire [WIDTH - 1 : 0] wr_data,
     input wire rd_clk, rd_reset,
     output wire rd_valid,
     input wire rd_ready,
     output wire [WIDTH - 1 : 0] rd_data);
    reg [ADDR_BITS : 0] wr_ptr, rd_ptr;
    wire [ADDR_BITS : 0] wr_next = wr_ptr + 1'b1;
    wire [ADDR_BITS : 0] rd_next = rd_ptr + 1'b1;

    // Register Gray pointers before crossing. Bound each bus to one source
    // clock period so successive bit changes cannot arrive out of order.
    reg [ADDR_BITS : 0] wr_gray, rd_gray;
    (* async_reg = "true", keep = 1 *) reg [ADDR_BITS : 0] wr_gray_meta;
    (* async_reg = "true", keep = 1 *) reg [ADDR_BITS : 0] wr_gray_sync;
    (* async_reg = "true", keep = 1 *) reg [ADDR_BITS : 0] rd_gray_meta;
    (* async_reg = "true", keep = 1 *) reg [ADDR_BITS : 0] rd_gray_sync;

    // One full lap toggles the top two Gray bits. A delayed remote pointer
    // can only postpone reuse of a slot or visibility of a new word.
    localparam [ADDR_BITS : 0] FULL_MASK = {2'b11, {(ADDR_BITS - 1){1'b0}}};
    assign wr_ready = !wr_reset && wr_gray != (rd_gray_sync ^ FULL_MASK);
    assign rd_valid = !rd_reset && rd_gray != wr_gray_sync;

    // The read address stays on the oldest word until the reader accepts it.
    (* ram_style = "distributed" *)
        reg [WIDTH - 1 : 0] mem[0 : (1 << ADDR_BITS) - 1];
    assign rd_data = mem[rd_ptr[ADDR_BITS - 1 : 0]];
    always @(posedge wr_clk)
        if (wr_valid && wr_ready)
            mem[wr_ptr[ADDR_BITS - 1 : 0]] <= wr_data;

    always @(posedge wr_clk)
    begin
        if (wr_reset)
        begin
            wr_ptr <= 0;
            wr_gray <= 0;
            rd_gray_meta <= 0;
            rd_gray_sync <= 0;
        end
        else
        begin
            rd_gray_meta <= rd_gray;
            rd_gray_sync <= rd_gray_meta;
            if (wr_valid && wr_ready)
            begin
                wr_ptr <= wr_next;
                wr_gray <= wr_next ^ (wr_next >> 1);
            end
        end
    end

    always @(posedge rd_clk)
    begin
        if (rd_reset)
        begin
            rd_ptr <= 0;
            rd_gray <= 0;
            wr_gray_meta <= 0;
            wr_gray_sync <= 0;
        end
        else
        begin
            wr_gray_meta <= wr_gray;
            wr_gray_sync <= wr_gray_meta;
            if (rd_valid && rd_ready)
            begin
                rd_ptr <= rd_next;
                rd_gray <= rd_next ^ (rd_next >> 1);
            end
        end
    end
endmodule
