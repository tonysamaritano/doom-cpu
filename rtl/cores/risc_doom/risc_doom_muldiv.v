`include "risc_doom_muldiv_ops.vh"

// Iterative arithmetic accepts a MEM request and pulses done with its result.
// Pipelined arithmetic uses the EX operand and advancement ports.
module risc_doom_muldiv
    #(parameter ENABLE_DFIX = 0,
      parameter MULTIPLIER = 1,
      parameter DIVIDER = 0)
    (input wire clk, reset,
     input wire req_valid,
     output wire req_ready,
     input wire [3 : 0] op,
     input wire [31 : 0] lhs, rhs,
     output wire done,
     output wire [31 : 0] result,

     // The core routes unrolled arithmetic through its EX/MEM transfer.
     // The iterative operations use the request port.
     input wire multiply_advance,
     input wire [3 : 0] multiply_op,
     input wire [31 : 0] multiply_lhs, multiply_rhs,
     output wire [31 : 0] multiply_result, divide_result,

     // The deep divider advances all stages together. A low valid bit launches
     // a bubble. A pipeline flush clears its tokens without canceling other
     // work.
     input wire divide_pipe_advance, divide_pipe_valid, divide_pipe_reset,
     output wire divide_result_valid);

    localparam ARRAY_MULTIPLY = MULTIPLIER == 2;
    localparam ARRAY_DIVIDE = DIVIDER == 1;
    localparam DIVIDE_STAGES = 19;

    generate
        if (ARRAY_MULTIPLY)
        begin : array_multiply
            wire fixed_op;
            if (ENABLE_DFIX != 0)
                assign fixed_op = multiply_op[3];
            else
                assign fixed_op = 1'b0;
            wire extend_a =
                     (fixed_op || multiply_op == `RISC_DOOM_MULDIV_MULH ||
                      multiply_op == `RISC_DOOM_MULDIV_MULHSU) &&
                     multiply_lhs[31];
            wire extend_b =
                     (fixed_op || multiply_op == `RISC_DOOM_MULDIV_MULH) &&
                     multiply_rhs[31];
            wire [63 : 0] a = {{32{extend_a}}, multiply_lhs};
            wire [34 : 0] b = {{2{extend_b}}, multiply_rhs, 1'b0};
            wire [64 * 18 - 1 : 0] rows;
            wire [63 : 0] correction;
            wire [3 : 0] result_op;
            genvar digit_index, stage, group_index;
            for (digit_index = 0; digit_index < 17;
                 digit_index = digit_index + 1)
            begin : booth_digit
                wire [2 : 0] digit = b[2 * digit_index +: 3];
                wire once = digit[1] ^ digit[0];
                wire twice = !once && (digit[2] ^ digit[1]);
                wire [63 : 0] magnitude =
                                  (a & {64{once}}) | ((a << 1) & {64{twice}});
                // Put the two's-complement carry-ins in their own tree row.
                assign rows[64 * digit_index +: 64] =
                           (magnitude ^ {64{digit[2]}}) << (2 * digit_index);
                assign correction[2 * digit_index +: 2] = {1'b0, digit[2]};
            end
            assign correction[63 : 34] = 0;
            assign rows[64 * 17 +: 64] = correction;

            // Reduce 18 Booth/correction rows to two with carry-save adders.
            for (stage = 0; stage < 6; stage = stage + 1)
            begin : reduction
                localparam INPUTS = stage == 0   ? 18
                                    : stage == 1 ? 12
                                    : stage == 2 ? 8
                                    : stage == 3 ? 6
                                    : stage == 4 ? 4
                                                 : 3;
                localparam OUTPUTS = (INPUTS / 3) * 2 + INPUTS % 3;
                wire [64 * INPUTS - 1 : 0] inputs;
                wire [64 * OUTPUTS - 1 : 0] compressed, values;
                if (stage == 0)
                    assign inputs = rows;
                else
                    assign inputs = reduction[stage - 1].values;
                for (group_index = 0; group_index < INPUTS / 3;
                     group_index = group_index + 1)
                begin : carry_save
                    wire [63 : 0] a_row = inputs[64 * (3 * group_index) +: 64];
                    wire [63 : 0] b_row =
                                      inputs[64 * (3 * group_index + 1) +: 64];
                    wire [63 : 0] c_row =
                                      inputs[64 * (3 * group_index + 2) +: 64];
                    assign compressed[128 * group_index +: 64] =
                               a_row ^ b_row ^ c_row;
                    assign compressed[128 * group_index + 64 +: 64] =
                               ((a_row & b_row) | (a_row & c_row) |
                                (b_row & c_row))
                               << 1;
                end
                if (INPUTS % 3 != 0)
                    assign compressed[64 * OUTPUTS - 1 -: 64 * (INPUTS % 3)] =
                               inputs[64 * INPUTS - 1 -: 64 * (INPUTS % 3)];
                if (stage == 5)
                begin : pipeline_register
                    reg [64 * OUTPUTS - 1 : 0] held_values;
                    reg [3 : 0] held_op;
                    always @(posedge clk)
                        if (multiply_advance)
                        begin
                            held_values <= compressed;
                            held_op <= multiply_op;
                        end
                    assign values = held_values;
                    assign result_op = held_op;
                end
                else
                    assign values = compressed;
            end
            wire [63 : 0] full_product = reduction[5].values[63 : 0] +
                                         reduction[5].values[127 : 64];
            wire high_word = result_op != `RISC_DOOM_MULDIV_MUL;
            wire [31 : 0] integer_word = high_word ? full_product[63 : 32]
                                                   : full_product[31 : 0];
            if (ENABLE_DFIX != 0)
                assign multiply_result =
                           result_op[3] ? full_product[47 : 16] : integer_word;
            else
                assign multiply_result = integer_word;
        end
        else
        begin : without_array_multiply
            assign multiply_result = 32'b0;
        end

        if (ARRAY_DIVIDE)
        begin : array_divide
            wire unsigned_op = multiply_op[0];
            wire a_negative = !unsigned_op && multiply_lhs[31];
            wire b_negative = !unsigned_op && multiply_rhs[31];
            wire [31 : 0] a_magnitude =
                              a_negative ? -multiply_lhs : multiply_lhs;
            wire [31 : 0] b_magnitude =
                              b_negative ? -multiply_rhs : multiply_rhs;
            wire request_rem = multiply_op[1];
            wire zero_divisor = multiply_rhs == 0;
            wire neg_quotient = a_negative ^ b_negative;
            wire negative_result = request_rem ? a_negative : neg_quotient;

            wire [63 : 0] digit_seed;
            wire [31 : 0] digit_divisor;
            wire [33 : 0] digit_triple;
            wire [34 : 0] digit_status;
            begin : retimed_preprocessing
                // Separate signed magnitude conversion from triple generation
                // and the fixed-point overflow test before the first digit.
                wire fixed_requested;
                if (ENABLE_DFIX != 0)
                    assign fixed_requested = multiply_op[3];
                else
                    assign fixed_requested = 1'b0;
                reg [31 : 0] abs_a, abs_b, fallback;
                reg req_fixed, req_rem, zero_rhs, negate_quotient, negate_value;
                always @(posedge clk)
                    if (!reset && divide_pipe_advance)
                    begin
                        abs_a <= a_magnitude;
                        abs_b <= b_magnitude;
                        fallback <= request_rem ? multiply_lhs : 32'hffffffff;
                        req_fixed <= fixed_requested;
                        req_rem <= request_rem;
                        zero_rhs <= zero_divisor;
                        negate_quotient <= neg_quotient;
                        negate_value <= negative_result;
                    end
                wire clamp = req_fixed && {14'b0, abs_a[31 : 14]} >= abs_b;
                reg [63 : 0] held_seed;
                reg [31 : 0] held_divisor;
                reg [33 : 0] held_triple;
                reg [34 : 0] held_status;
                always @(posedge clk)
                    if (!reset && divide_pipe_advance)
                    begin
                        held_seed <=
                            req_fixed ? {16'b0, abs_a, 16'b0} : {32'b0, abs_a};
                        held_divisor <= abs_b;
                        held_triple <= {2'b0, abs_b} + {1'b0, abs_b, 1'b0};
                        held_status <=
                            {req_rem, negate_value, clamp || zero_rhs,
                             clamp ? (negate_quotient ? 32'h80000000
                                                      : 32'h7fffffff)
                                   : fallback};
                    end
                assign digit_seed = held_seed;
                assign digit_divisor = held_divisor;
                assign digit_triple = held_triple;
                assign digit_status = held_status;
            end
            // Each row consumes two dividend bits and emits one radix-4
            // digit. Subtract D, 2D and 3D in parallel. The largest fitting
            // multiple leaves the next remainder smaller than D.
            genvar digit;
            for (digit = 0; digit < 16; digit = digit + 1)
            begin : row
                wire [63 : 0] input_state, output_state;
                wire [31 : 0] divisor;
                wire [33 : 0] triple_divisor;
                wire [34 : 0] status;
                if (digit == 0)
                begin : input_row
                    assign input_state = digit_seed;
                    assign divisor = digit_divisor;
                    assign triple_divisor = digit_triple;
                    assign status = digit_status;
                end
                else
                begin : pipeline_register
                    reg [63 : 0] held_state;
                    reg [31 : 0] held_divisor;
                    reg [33 : 0] held_triple;
                    reg [34 : 0] held_status;
                    always @(posedge clk)
                        if (!reset && divide_pipe_advance)
                        begin
                            held_state <= row[digit - 1].output_state;
                            held_divisor <= row[digit - 1].divisor;
                            held_triple <= row[digit - 1].triple_divisor;
                            held_status <= row[digit - 1].status;
                        end
                    assign input_state = held_state;
                    assign divisor = held_divisor;
                    assign triple_divisor = held_triple;
                    assign status = held_status;
                end

                wire [34 : 0] trial = {1'b0, input_state[63 : 30]};
                wire [34 : 0] minus_one = trial - {3'b0, divisor};
                wire [34 : 0] minus_two = trial - {2'b0, divisor, 1'b0};
                wire [34 : 0] minus_three = trial - {1'b0, triple_divisor};
                wire fits_one = !minus_one[34];
                wire fits_two = !minus_two[34];
                wire fits_three = !minus_three[34];
                wire [1 : 0] quotient_digit = {fits_two,
                                               fits_three ||
                                                   (fits_one && !fits_two)};
                wire [31 : 0] next_remainder = fits_three ? minus_three[31 : 0]
                                               : fits_two ? minus_two[31 : 0]
                                               : fits_one ? minus_one[31 : 0]
                                                          : trial[31 : 0];
                assign output_state = {next_remainder, input_state[29 : 0],
                                       quotient_digit};
            end

            wire [34 : 0] final_status;
            wire [63 : 0] final_state;
            begin : retimed_final_digit
                // Leave only result selection and sign correction after the
                // last registered radix-4 digit.
                reg [63 : 0] held_state;
                reg [34 : 0] held_status;
                always @(posedge clk)
                    if (!reset && divide_pipe_advance)
                    begin
                        held_state <= row[15].output_state;
                        held_status <= row[15].status;
                    end
                assign final_state = held_state;
                assign final_status = held_status;
            end
            wire [31 : 0] magnitude = final_status[34] ? final_state[63 : 32]
                                                       : final_state[31 : 0];
            wire [31 : 0] computed_result = final_status[32]
                                                ? final_status[31 : 0]
                                            : final_status[33] ? -magnitude
                                                               : magnitude;
            begin : output_register
                wire clear_pipeline = reset || divide_pipe_reset;
                reg [DIVIDE_STAGES - 1 : 0] valid;
                reg [31 : 0] held_result;
                always @(posedge clk)
                    if (clear_pipeline)
                        valid <= 0;
                    else if (divide_pipe_advance)
                    begin
                        valid <=
                            {valid[DIVIDE_STAGES - 2 : 0], divide_pipe_valid};
                        held_result <= computed_result;
                    end
                assign divide_result_valid =
                           !clear_pipeline && valid[DIVIDE_STAGES - 1];
                assign divide_result = held_result;
            end
        end
        else
        begin : without_array_divide
            assign divide_result = 32'b0;
            assign divide_result_valid = 1'b0;
        end

        if (!ARRAY_MULTIPLY || !ARRAY_DIVIDE)
        begin : iterative
            reg [5 : 0] cycles_remaining;
            reg divide, select_high, negate_division, completed;
            reg [32 : 0] operand;
            reg [34 : 0] work_high;
            reg [33 : 0] work_low;
            reg [31 : 0] registered_result;

            wire idle = cycles_remaining == 6'd0;
            wire request_divide;
            if (ARRAY_MULTIPLY)
            begin : divide_requests
                assign req_ready = !reset && idle && op[2];
                assign request_divide = 1'b1;
            end
            else if (ARRAY_DIVIDE)
            begin : multiply_requests
                assign req_ready = !reset && idle && !op[2];
                assign request_divide = 1'b0;
            end
            else
            begin : all_requests
                assign req_ready = !reset && idle;
                assign request_divide = op[2];
            end
            wire accept = req_ready && req_valid;
            assign done = !reset && completed;
            assign result = registered_result;

            // Low op bits select divide, remainder and unsigned division.
            wire request_remainder = op[1];
            wire signed_division = !op[0];
            wire negative_lhs = signed_division && lhs[31];
            wire negative_rhs = signed_division && rhs[31];
            wire [31 : 0] lhs_magnitude = negative_lhs ? -lhs : lhs;
            wire [31 : 0] rhs_magnitude = negative_rhs ? -rhs : rhs;
            wire negative_quotient = negative_lhs ^ negative_rhs;
            wire signed_m_lhs = op == `RISC_DOOM_MULDIV_MULH ||
                                op == `RISC_DOOM_MULDIV_MULHSU;
            wire signed_m_rhs = op == `RISC_DOOM_MULDIV_MULH;

            wire [34 : 0] multiplicand = {{2{operand[32]}}, operand};
            wire [34 : 0] multiply_term, next_product_high;
            wire [33 : 0] next_product_low;
            wire [31 : 0] product_high;
            wire negate_term;
            wire [34 : 0] partial =
                              divide ? {3'b0, work_high[30 : 0], work_low[31]}
                                     : work_high;
            // The carry-in completes two's complement for division and negative
            // digits.
            wire [34 : 0] multiply_addend = multiply_term ^ {
                35
                {
                    negate_term
                }
            };
            wire [34 : 0] addend = divide ? {3'b0, operand[31 : 0]}
                                          : multiply_addend;
            wire [34 : 0] step_sum =
                              partial + addend + {34'b0, divide || negate_term};
            wire quotient_bit = work_high[31] || step_sum[32];
            wire [31 : 0] division_magnitude = select_high ? work_high[31 : 0]
                                                           : work_low[31 : 0];

            wire signed_lhs, signed_rhs;
            wire [34 : 0] division_high;
            wire [33 : 0] division_low;
            wire [31 : 0] product, next_result;
            wire [5 : 0] request_cycles;
            wire next_completed;
            wire finishing = cycles_remaining == 6'd1;
            wire [5 : 0] iteration_cycles;
            wire [31 : 0] integer_product =
                              select_high ? product_high : work_low[31 : 0];
            wire [31 : 0] quotient_or_remainder = negate_division
                                                      ? -division_magnitude
                                                      : division_magnitude;
            wire [31 : 0] iteration_result =
                              divide ? quotient_or_remainder : product;
            wire [31 : 0] held_result = finishing ? iteration_result : result;

            if (ARRAY_MULTIPLY)
            begin : without_iterative_multiply
                assign iteration_cycles = 6'd33;
                assign multiply_term = 35'b0;
                assign negate_term = 1'b0;
                assign next_product_high = 35'b0;
                assign next_product_low = 34'b0;
                assign product_high = 32'b0;
            end
            else if (MULTIPLIER != 0)
            begin : booth4
                // A Booth digit uses two new bits and the previous pair's upper
                // bit. The sign-extended final pair handles the unsigned top
                // bit.
                reg previous_multiplier_bit;
                wire [2 : 0] digit = {work_low[1 : 0], previous_multiplier_bit};
                wire once = digit[1] ^ digit[0];
                wire twice = !once && (digit[2] ^ digit[1]);

                assign iteration_cycles = request_divide ? 6'd33 : 6'd18;
                assign multiply_term =
                           (multiplicand & {35{once}}) |
                           ({multiplicand[33 : 0], 1'b0} & {35{twice}});
                assign negate_term = digit[2];
                assign next_product_high = {{2{step_sum[34]}},
                                            step_sum[34 : 2]};
                assign next_product_low = {step_sum[1 : 0], work_low[33 : 2]};
                assign product_high = {work_high[29 : 0], work_low[33 : 32]};

                always @(posedge clk)
                    if (!reset)
                    begin
                        if (accept && !request_divide)
                            previous_multiplier_bit <= 1'b0;
                        else if (!idle && !finishing && !divide)
                            previous_multiplier_bit <= work_low[1];
                    end
            end
            else
            begin : radix2
                // Add one partial product per bit, subtracting the signed
                // multiplier's top bit. Keep the retained sign above bit 31.
                assign iteration_cycles = 6'd33;
                assign multiply_term = multiplicand & {35{work_low[0]}};
                assign negate_term = cycles_remaining == 6'd2 && work_low[32];
                assign next_product_high = {step_sum[34], step_sum[34 : 1]};
                assign next_product_low = {work_low[33 : 32], step_sum[0],
                                           work_low[31 : 1]};
                assign product_high = work_high[31 : 0];
            end

            if (ENABLE_DFIX != 0)
            begin : with_fixed
                wire request_fixed = op[3];
                wire saturate =
                         request_fixed && request_divide &&
                         {14'b0, lhs_magnitude[31 : 14]} >= rhs_magnitude;
                wire early_complete = accept && saturate;
                wire [31 : 0] clamped = negative_quotient ? 32'h80000000
                                                          : 32'h7fffffff;
                reg fixed_product;

                assign signed_lhs = signed_m_lhs || request_fixed;
                assign signed_rhs = signed_m_rhs || request_fixed;
                // Split |lhs| << 16 across remainder and dividend. The
                // saturation guard puts the initial remainder below the
                // divisor.
                assign division_high = request_fixed
                                           ? {19'b0, lhs_magnitude[31 : 16]}
                                           : 35'b0;
                assign division_low = request_fixed
                                          ? {2'b0, lhs_magnitude[15 : 0], 16'b0}
                                          : {2'b0, lhs_magnitude};
                assign request_cycles = saturate ? 6'd0 : iteration_cycles;
                assign product = fixed_product
                                     ? {product_high[15 : 0], work_low[31 : 16]}
                                     : integer_product;
                assign next_completed = finishing || early_complete;
                // Prepare the clamp locally while idle. Only an accepted
                // saturating request publishes it via done. A normal divide
                // overwrites it at finishing. This keeps WB cancellation off
                // the wide result register's write enable.
                wire prepare_clamp = idle && request_fixed && request_divide;
                assign next_result = prepare_clamp ? clamped : held_result;
                always @(posedge clk)
                    if (accept)
                        fixed_product <= request_fixed;
            end
            else
            begin : without_fixed
                assign signed_lhs = signed_m_lhs;
                assign signed_rhs = signed_m_rhs;
                assign division_high = 0;
                assign division_low = {2'b0, lhs_magnitude};
                assign request_cycles = iteration_cycles;
                assign product = integer_product;
                assign next_completed = finishing;
                assign next_result = held_result;
            end

            always @(posedge clk)
            begin
                if (reset)
                begin
                    cycles_remaining <= 6'd0;
                    completed <= 1'b0;
                    registered_result <= 32'b0;
                end
                else
                begin
                    completed <= next_completed;
                    registered_result <= next_result;
                    if (idle)
                    begin
                        if (accept)
                        begin
                            divide <= request_divide;
                            cycles_remaining <= request_cycles;
                            if (request_divide)
                            begin
                                select_high <= request_remainder;
                                negate_division <=
                                    request_remainder
                                        ? negative_lhs
                                        : negative_quotient && rhs != 32'b0;
                                operand <= {1'b0, ~rhs_magnitude};
                                work_high <= division_high;
                                work_low <= division_low;
                            end
                            else
                            begin
                                select_high <= op != `RISC_DOOM_MULDIV_MUL;
                                operand <= {signed_lhs && lhs[31], lhs};
                                work_high <= 35'b0;
                                work_low <= {{2{signed_rhs && rhs[31]}}, rhs};
                            end
                        end
                    end
                    else
                    begin
                        cycles_remaining <= cycles_remaining - 1'b1;
                        if (!finishing)
                        begin
                            if (divide)
                            begin
                                work_high <= quotient_bit
                                                 ? {3'b0, step_sum[31 : 0]}
                                                 : partial;
                                work_low <=
                                    {2'b0, work_low[30 : 0], quotient_bit};
                            end
                            else
                            begin
                                work_high <= next_product_high;
                                work_low <= next_product_low;
                            end
                        end
                    end
                end
            end
        end
        else
        begin : without_iterative
            assign req_ready = 1'b0;
            assign done = 1'b0;
            assign result = 32'b0;
        end
    endgenerate
endmodule
