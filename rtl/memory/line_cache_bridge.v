// Expand a queued line read into four consecutive DDR beats. The cache
// permits one refill at a time, but stores can precede or follow its beats
// while replies are in flight. Each accepted beat has one ordered reply.
module line_cache_bridge
    (input wire clk, reset,
     input wire valid,
     output wire ready,
     input wire store, operand,
     input wire [27 : 2] addr,
     input wire [31 : 0] data,
     input wire [3 : 0] mask,
     output wire req_valid,
     input wire req_ready,
     output reg req_write,
     output reg [23 : 0] req_addr,
     output reg [15 : 0] req_mask,
     output wire [127 : 0] req_data,
     input wire rsp_valid,
     input wire [127 : 0] rsp_data,
     output reg i_fill, d_fill,
     output reg [23 : 0] fill_addr,
     output reg [127 : 0] fill_data,
     output reg complete);

    // A ring of sixteen reply tags. Equal offsets one lap apart mean
    // full. Neither the request nor the FIFO head depends on rsp_valid.
    reg [4 : 0] sent, retired;
    reg [15 : 0] reads;
    wire full = sent == {~retired[4], retired[3 : 0]};
    reg issuing;
    assign req_valid = !reset && issuing && !full;
    wire issue = req_valid && req_ready;
    wire reply = rsp_valid && sent != retired;
    wire read_reply = reply && reads[retired[3 : 0]];
    always @(posedge clk)
    begin
        if (reset)
        begin
            sent <= 0;
            retired <= 0;
        end
        else
        begin
            if (issue)
            begin
                reads[sent[3 : 0]] <= !req_write;
                sent <= sent + 1'b1;
            end
            if (reply)
                retired <= retired + 1'b1;
        end
    end

    // Hold the DDR offer stable through arbitrary controller stalls.
    // Consume the next command as the previous one's last beat issues.
    reg [31 : 0] word;
    reg [23 : 2] line;
    reg target_d;
    assign req_data = {4{word}};
    assign ready = !reset &&
                   (!issuing || (issue && (req_write || &req_addr[1 : 0])));
    always @(posedge clk)
    begin
        if (reset)
            issuing <= 0;
        else if (ready)
        begin
            issuing <= valid;
            if (valid)
            begin
                req_write <= store;
                word <= data;
                req_addr <= {addr[27 : 6], store ? addr[5 : 4] : 2'b00};
                req_mask <=
                    store ? ({12'b0, mask} << {addr[3 : 2], 2'b00}) : 16'hffff;
                if (!store)
                begin
                    line <= addr[27 : 6];
                    target_d <= operand;
                end
            end
        end
        else if (issue)
            req_addr[1 : 0] <= req_addr[1 : 0] + 1'b1;
    end

    // The last registered fill is written to the bank on the same edge
    // as the completion toggle. Only then can the CPU publish its tag.
    reg [1 : 0] returned;
    always @(posedge clk)
    begin
        i_fill <= 0;
        d_fill <= 0;
        if (reset)
        begin
            returned <= 0;
            complete <= 0;
        end
        else
        begin
            if (read_reply)
            begin
                fill_addr <= {line, returned};
                fill_data <= rsp_data;
                i_fill <= !target_d;
                d_fill <= target_d;
                returned <= returned + 1'b1;
            end
            if ((i_fill || d_fill) && &fill_addr[1 : 0])
                complete <= !complete;
        end
    end
endmodule
