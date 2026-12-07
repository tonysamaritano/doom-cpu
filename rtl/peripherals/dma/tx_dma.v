// Single-channel SRAM reader and backpressured byte-stream source.
// Destination decoding belongs to the SoC.
module tx_dma
    #(parameter [31 : 0] MEMORY_BASE = 32'h10000000, MEMORY_MASK = 32'hfff80000)
    (input wire clk, reset,
     input wire req_valid, req_write,
     input wire [2 : 0] req_word,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire req_ready,
     output reg [31 : 0] rsp_data,
     output wire rsp_valid,
     output wire irq,
     output wire read_valid,
     output wire [31 : 0] read_address,
     input wire read_ready, read_rsp_valid,
     input wire [31 : 0] read_rsp_data,
     output reg [31 : 0] destination,
     input wire destination_valid,
     output wire tx_valid,
     output wire [7 : 0] tx_data,
     input wire tx_ready);
    localparam IDLE = 2'd0, READ = 2'd1, WAIT_WORD = 2'd2, SEND = 2'd3;
    localparam SOURCE = 3'd0, DEST = 3'd1, COUNT = 3'd2, COMMAND = 3'd3,
               WAIT_STATUS = 3'd4;
    reg [1 : 0] state;
    reg pending, done, error, swap_pairs;
    reg [31 : 0] source, remaining, buffer_word;
    wire busy = state != IDLE;
    wire [31 : 0] status = {29'b0, error, done, busy};
    wire wait_read = req_word == WAIT_STATUS && !req_write && (&req_mask);
    wire accept = req_valid && req_ready;
    localparam [31 : 0] LAST_BYTE = MEMORY_BASE | ~MEMORY_MASK;
    wire in_bounds = (source & MEMORY_MASK) == MEMORY_BASE &&
                     remaining - 1'b1 <= (LAST_BYTE - source);
    // Pair swap emits the high byte of each aligned 16-bit pixel first.
    wire unsupported_command = |req_data[7 : 2];
    wire bad_transfer =
             remaining != 0 && (!in_bounds || !destination_valid ||
                                (req_data[1] && (source[0] || remaining[0])));
    wire rejected = unsupported_command || bad_transfer;
    wire [1 : 0] lane = {source[1], source[0] ^ swap_pairs};
    assign read_address = {source[31 : 2], 2'b0};
    assign read_valid = !reset && state == READ;
    assign tx_valid = !reset && state == SEND;
    assign tx_data = buffer_word[8 * lane +: 8];
    assign req_ready = !reset && !(wait_read && busy);
    assign rsp_valid = !reset && pending;
    assign irq = !reset && (done || error);
    always @(posedge clk)
    begin
        if (reset)
        begin
            state <= IDLE;
            source <= 0;
            destination <= 0;
            remaining <= 0;
            buffer_word <= 0;
            swap_pairs <= 0;
            pending <= 0;
            done <= 0;
            error <= 0;
            rsp_data <= 0;
        end
        else
        begin
            pending <= accept;
            if (accept)
            begin
                rsp_data <= 0;
                if (!req_write)
                begin
                    case (req_word)
                        SOURCE:
                            rsp_data <= source;
                        DEST:
                            rsp_data <= destination;
                        COUNT:
                            rsp_data <= remaining;
                        COMMAND:
                            rsp_data <= status;
                        WAIT_STATUS:
                            if (wait_read)
                                rsp_data <= status;
                        default:
                            ;
                    endcase
                end
                else if (!busy)
                begin
                    if (&req_mask)
                    begin
                        case (req_word)
                            SOURCE:
                                source <= req_data;
                            DEST:
                                destination <= req_data;
                            COUNT:
                                remaining <= req_data;
                            default:
                                ;
                        endcase
                    end
                    if (req_word == COMMAND && req_mask[0])
                    begin
                        if (req_data[0])
                        begin
                            done <= remaining == 0 && !rejected;
                            error <= rejected;
                            swap_pairs <= req_data[1];
                            if (remaining != 0 && !rejected)
                                state <= READ;
                        end
                        else if (req_data[7 : 0] == 8'h04)
                        begin
                            done <= 0;
                            error <= 0;
                        end
                    end
                end
            end
            case (state)
                READ:
                    if (read_ready)
                        state <= WAIT_WORD;
                WAIT_WORD:
                    if (read_rsp_valid)
                    begin
                        buffer_word <= read_rsp_data;
                        state <= SEND;
                    end
                SEND:
                    if (tx_ready)
                    begin
                        source <= source + 1'b1;
                        remaining <= remaining - 1'b1;
                        if (remaining == 1)
                        begin
                            done <= 1;
                            state <= IDLE;
                        end
                        else if (source[1 : 0] == 3)
                            state <= READ;
                    end
                default:
                    ;
            endcase
        end
    end
endmodule
