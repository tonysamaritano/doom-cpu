// Send an immutable 320 x 200 INDEX8 snapshot and its RGB565 palette.
// Firmware writes two 28-halfword header templates in network order.
// Word 20 holds the folded UDP seed (pseudo-header plus static fields).
// Words 25..27 are the sequence and part. Payload is written first so
// the checksum needs one pass and no extra copy before queue publication.
module indexed_scanout
    #(parameter integer CLOCK_HZ = 0)
    (input wire clk, reset, launch, configure,
     input wire [23 : 0] data,
     output wire idle,
     output reg [31 : 0] frames,
     output wire read, palette_read,
     output wire [13 : 0] word_address,
     input wire [31 : 0] word,
     output wire [7 : 0] index,
     input wire [15 : 0] pixel,
     input wire space,
     output wire put, commit,
     output wire [8 : 0] address,
     output wire [31 : 0] payload,
     output wire [10 : 0] length);

    localparam IDLE = 0, RESERVE = 1, SEED = 2, HIGH = 3, LOW = 4, REQUEST = 5,
               SAMPLE = 6, FOLD = 7, CARRY = 8, HEADER = 9, COMMIT = 10;
    reg [3 : 0] state;
    reg [15 : 0] headers[0 : 63];
    reg [5 : 0] part;
    reg [9 : 0] halfword;
    reg [13 : 0] cursor;
    reg [25 : 0] sum;
    reg [15 : 0] first;
    reg [31 : 0] sequence_id;
    // Allow at least 4 ms for two full packets at 10 Mb/s, including a
    // competing CPU slot. Round up to a power of two for a carry test.
    localparam integer WAIT_BITS = $clog2((CLOCK_HZ + 249) / 250);
    if (CLOCK_HZ < 1000)
    begin : invalid_clock
        indexed_scanout_requires_clock_hz invalid();
    end
    reg [WAIT_BITS - 1 : 0] waited;
    wire colors = part == 50;
    wire [4 : 0] field = state == HEADER ? halfword[4 : 0] : 20;
    wire [15 : 0] template_word = headers[{colors, field}];
    // A computed zero must travel as all ones. Zero on the wire would
    // disable IPv4 UDP checksum verification for exactly those packets.
    wire [15 : 0] check = &sum[15 : 0] ? 16'hffff : ~sum[15 : 0];
    wire [15 : 0] header = field == 20   ? check
                           : field == 25 ? sequence_id[31 : 16]
                           : field == 26 ? sequence_id[15 : 0]
                           : field == 27 ? {10'b0, part}
                                         : template_word;
    wire [15 : 0] pair = halfword[0] ? word[31 : 16] : word[15 : 0];
    wire[15 : 0] sample = colors ? pixel : {pair[7 : 0], pair[15 : 8]};
    wire [15 : 0] current = state == HEADER ? header : sample;
    wire last = halfword == (colors ? 255 : 639);

    assign idle = state == IDLE;
    assign read = state == REQUEST && !colors;
    assign palette_read = state == REQUEST && colors;
    assign word_address = cursor;
    assign index = halfword[7 : 0];
    assign put = !reset && (state == SAMPLE || state == HEADER) && halfword[0];
    assign address =
               state == HEADER ? halfword[9 : 1] : 9'd14 + halfword[9 : 1];
    assign payload = {current[7 : 0], current[15 : 8], first[7 : 0],
                      first[15 : 8]};
    assign length = colors ? 568 : 1336;
    assign commit = !reset && state == COMMIT;
    always @(posedge clk)
    begin
        if (configure && idle)
            headers[data[21 : 16]] <= data[15 : 0];
        if (reset || state != RESERVE)
            waited <= 0;
        else
            waited <= waited + 1'b1;
        if (reset)
        begin
            state <= IDLE;
            frames <= 0;
            sequence_id <= 32'hffffffff;
        end
        else
        begin
            case (state)
                IDLE:
                    if (launch)
                    begin
                        // Queued stripes can outlive a dropped picture.
                        sequence_id <= sequence_id + 1'b1;
                        cursor <= 0;
                        part <= 0;
                        state <= RESERVE;
                    end
                // One producer. Once space is advertised it remains
                // reserved until commit, even if the PHY clock stops.
                RESERVE:
                    if (space)
                    begin
                        halfword <= 0;
                        sum <= {20'b0, part};
                        state <= SEED;
                    end
                    else if (&waited)
                        state <= IDLE;
                SEED: begin
                    sum <= sum + {10'b0, template_word};
                    state <= HIGH;
                end
                HIGH: begin
                    sum <= sum + {10'b0, sequence_id[31 : 16]};
                    state <= LOW;
                end
                LOW: begin
                    sum <= sum + {10'b0, sequence_id[15 : 0]};
                    state <= REQUEST;
                end
                REQUEST:
                    state <= SAMPLE;
                SAMPLE: begin
                    sum <= sum + {10'b0, sample};
                    first <= sample;
                    if (halfword[0] && !colors)
                        cursor <= cursor + 1'b1;
                    halfword <= last ? 0 : halfword + 1'b1;
                    state <= last ? FOLD : REQUEST;
                end
                FOLD: begin
                    sum <= {10'b0, sum[15 : 0]} + {16'b0, sum[25 : 16]};
                    state <= CARRY;
                end
                CARRY: begin
                    sum <= {10'b0, sum[15 : 0]} + {25'b0, sum[16]};
                    state <= HEADER;
                end
                HEADER: begin
                    first <= header;
                    halfword <= halfword + 1'b1;
                    if (halfword == 27)
                        state <= COMMIT;
                end
                COMMIT: begin
                    if (colors)
                    begin
                        frames <= frames + 1'b1;
                        state <= IDLE;
                    end
                    else
                    begin
                        part <= part + 1'b1;
                        state <= RESERVE;
                    end
                end
                default:
                    state <= IDLE;
            endcase
        end
    end
endmodule
