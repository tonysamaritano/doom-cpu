// Exercise a pipelined, in-order 128-bit Wishbone port. Counters include
// backpressure and the drain through the final ACK of each phase.
module ddr3_bench
    #(parameter integer ADDR_BITS = 24, SAMPLE_BITS = 16, TIMEOUT_BITS = 22)
    (input wire clk, reset, start, calibrated,
     output wire stb, we,
     output wire [23 : 0] addr,
     output wire [127 : 0] wdata,
     output wire [15 : 0] wmask,
     input wire stall, ack,
     input wire [127 : 0] rdata,
     output wire [3 : 0] phase,
     output reg [31 : 0] write_cycles, read_cycles, latency_cycles,
     output wire [23 : 0] fail_addr,
     output reg [127 : 0] fail_xor);
    localparam [3 : 0] IDLE = 0, FILL = 1, VERIFY = 2, INVERT = 3, CHECK = 4,
                       SAMPLE = 5, PASS = 6, MISMATCH = 7, TIMEOUT = 8,
                       LOST = 9, INVALID = 10, MASK = 11;
    localparam [ADDR_BITS - 1 : 0] LAST_SAMPLE = (1 << SAMPLE_BITS) - 1;
    reg [ADDR_BITS - 1 : 0] issued, returned;
    reg draining;
    reg [3 : 0] state;
    reg [23 : 0] captured_addr;
    // Register the comparison before reducing 128 bits to a stop signal.
    // A bad final ACK must override even the transition into PASS.
    wire mismatch = |fail_xor;
    assign phase = mismatch ? MISMATCH : state;
    assign fail_addr = mismatch ? captured_addr : 0;
    reg [TIMEOUT_BITS - 1 : 0] quiet;
    wire testing_masks = state == MASK;
    wire active =
             !mismatch && ((state >= FILL && state <= SAMPLE) || testing_masks);
    wire sample = state == SAMPLE;
    wire [ADDR_BITS - 1 : 0] last = sample ? LAST_SAMPLE : {ADDR_BITS{1'b1}};

    // The address is encoded in every burst. Each lane has its own pattern.
    // A second pass inverts all 128 bits at every location.
    function [127 : 0] pattern;
        input [23 : 0] index;
        input inverse;
        reg [31 : 0] seed;
        begin
            seed = {index[7 : 0] ^ index[23 : 16], index};
            pattern = {seed,
                       {seed[12 : 0], seed[31 : 13]},
                       {seed[20 : 0], seed[31 : 21]},
                       {seed[4 : 0], seed[31 : 5]}};
            pattern = pattern ^ 128'h96c31e4b_3ca576d2_875af12c_69b4de03;
            if (inverse)
                pattern = ~pattern;
        end
    endfunction

    // Bit reversal visits one burst in each equal-sized memory region.
    function [23 : 0] address;
        input [ADDR_BITS - 1 : 0] index;
        input scattered;
        integer i;
        begin
            address = 0;
            for (i = 0; i < ADDR_BITS; i = i + 1)
                address[i] = scattered ? index[ADDR_BITS - 1 - i] : index[i];
        end
    endfunction

    // Before timing, clear burst zero and alternate a one-byte store and
    // a read for every lane. Unselected bytes carry the complement of the
    // previous contents, so a dropped mask cannot pass by coincidence.
    reg [5 : 0] step;
    reg [127 : 0] expected;
    assign wmask = testing_masks && step[0] ? (16'b1 << step[4 : 1]) : 16'hffff;
    assign stb = active && !reset && calibrated && !draining &&
                 (!sample || issued == returned);
    assign we = testing_masks ? (step == 0 || step[0])
                              : (state == FILL || state == INVERT);
    assign addr = address(issued, sample);
    assign wdata = testing_masks ? (step == 0 ? 128'b0 : ~expected)
                                 : pattern(addr, state == INVERT);
    wire [23 : 0] reply_address = address(returned, sample);
    wire [127 : 0] difference =
                       rdata ^ (testing_masks
                                    ? expected
                                    : pattern(reply_address, state != VERIFY));
    wire accept = stb && !stall;
    wire [31 : 0] cycles = we ? write_cycles
                              : (sample ? latency_cycles : read_cycles);

    always @(posedge clk)
    begin
        if (reset || (start && !mismatch && calibrated &&
                      (state == IDLE || state == PASS)))
        begin
            state <= reset ? IDLE : MASK;
            step <= 0;
            expected <= 0;
            issued <= 0;
            returned <= 0;
            draining <= 0;
            quiet <= 0;
            write_cycles <= 0;
            read_cycles <= 0;
            latency_cycles <= 0;
            captured_addr <= 0;
            fail_xor <= 0;
        end
        else if (active)
        begin
            if (!testing_masks)
            begin
                if (we)
                    write_cycles <= write_cycles + 1'b1;
                else if (sample)
                    latency_cycles <= latency_cycles + 1'b1;
                else if (state == VERIFY || state == CHECK)
                    read_cycles <= read_cycles + 1'b1;
            end

            if (accept)
            begin
                if (!testing_masks)
                    issued <= issued + 1'b1;
                draining <= testing_masks || issued == last;
            end
            quiet <= (accept || ack) ? 0 : quiet + 1'b1;

            if (!calibrated)
                state <= LOST;
            else if (&cycles ||
                     (ack && issued == returned && !draining && !accept))
                state <= INVALID;
            else if (&quiet && !accept && !ack)
                state <= TIMEOUT;
            else if (ack)
            begin
                if (!we)
                begin
                    captured_addr <= reply_address;
                    fail_xor <= difference;
                end
                if (testing_masks)
                begin
                    draining <= 0;
                    if (step[0])
                        expected <= {expected[119 : 0], 8'hff};
                    if (step == 32)
                        state <= FILL;
                    step <= step + 1'b1;
                end
                else if (returned == last)
                begin
                    issued <= 0;
                    returned <= 0;
                    draining <= 0;
                    state <= state + 1'b1;
                end
                else
                    returned <= returned + 1'b1;
            end
        end
    end
endmodule
