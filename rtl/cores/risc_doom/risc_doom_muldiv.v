`include "risc_doom_muldiv_ops.vh"

// The RD32IM integer unit accepts one request and pulses done with its result.
// Shared reset cancels pending work. Inputs may change after acceptance.
module risc_doom_muldiv
    #(parameter ENABLE_DFIX = 0,
      parameter MULTIPLIER = 1)
    (input wire clk, reset,
     input wire req_valid,
     output wire req_ready,
     input wire [3 : 0] op,
     input wire [31 : 0] lhs, rhs,
     output wire done,
     output reg [31 : 0] result);

    reg [5 : 0] cycles_remaining;
    reg divide, select_high, negate_division, completed;
    reg [32 : 0] operand;
    reg [34 : 0] work_high;
    reg [33 : 0] work_low;

    wire idle = cycles_remaining == 6'd0;
    assign req_ready = !reset && idle;
    assign done = !reset && completed;

    // Low op bits select divide, remainder and unsigned division.
    wire request_divide = op[2];
    wire request_remainder = op[1];
    wire signed_division = !op[0];
    wire negative_lhs = signed_division && lhs[31];
    wire negative_rhs = signed_division && rhs[31];
    wire [31 : 0] lhs_magnitude = negative_lhs ? -lhs : lhs;
    wire [31 : 0] rhs_magnitude = negative_rhs ? -rhs : rhs;
    wire negative_quotient = negative_lhs ^ negative_rhs;
    wire signed_m_lhs =
             op == `RISC_DOOM_MULDIV_MULH || op == `RISC_DOOM_MULDIV_MULHSU;
    wire signed_m_rhs = op == `RISC_DOOM_MULDIV_MULH;

    wire [34 : 0] multiplicand = {{2{operand[32]}}, operand};
    wire [34 : 0] multiply_term, next_product_high;
    wire [33 : 0] next_product_low;
    wire [31 : 0] product_high;
    wire negate_term;
    wire [34 : 0] partial = divide ? {3'b0, work_high[30 : 0], work_low[31]}
                                   : work_high;
    // The carry-in completes two's complement for division and negative digits.
    wire [34 : 0] multiply_addend = multiply_term ^ {
        35
        {
            negate_term
        }
    };
    wire [34 : 0] addend = divide ? {3'b0, operand[31 : 0]} : multiply_addend;
    wire [34 : 0] step_sum = partial + addend + {34'b0, divide || negate_term};
    wire quotient_bit = work_high[31] || step_sum[32];
    wire [31 : 0] division_magnitude =
                      select_high ? work_high[31 : 0] : work_low[31 : 0];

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
    wire [31 : 0] quotient_or_remainder = negate_division ? -division_magnitude
                                                          : division_magnitude;
    wire [31 : 0] iteration_result = divide ? quotient_or_remainder : product;
    wire [31 : 0] held_result = finishing ? iteration_result : result;

    generate
        if (MULTIPLIER != 0)
        begin : booth4
            // A Booth digit uses two new bits and the previous pair's upper
            // bit. The sign-extended final pair handles the unsigned top bit.
            reg previous_multiplier_bit;
            wire [2 : 0] digit = {work_low[1 : 0], previous_multiplier_bit};
            wire once = digit[1] ^ digit[0];
            wire twice = !once && (digit[2] ^ digit[1]);

            assign iteration_cycles = request_divide ? 6'd33 : 6'd18;
            assign multiply_term = (multiplicand & {35{once}}) |
                                   ({multiplicand[33 : 0], 1'b0} & {35{twice}});
            assign negate_term = digit[2];
            assign next_product_high = {{2{step_sum[34]}}, step_sum[34 : 2]};
            assign next_product_low = {step_sum[1 : 0], work_low[33 : 2]};
            assign product_high = {work_high[29 : 0], work_low[33 : 32]};

            always @(posedge clk)
                if (!reset)
                begin
                    if (idle && req_valid && !request_divide)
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
            wire saturate = request_fixed && request_divide &&
                            {14'b0, lhs_magnitude[31 : 14]} >= rhs_magnitude;
            wire early_complete = idle && req_valid && saturate;
            wire [31 : 0] clamped =
                              negative_quotient ? 32'h80000000 : 32'h7fffffff;
            reg fixed_product;

            assign signed_lhs = signed_m_lhs || request_fixed;
            assign signed_rhs = signed_m_rhs || request_fixed;
            // Split |lhs| << 16 across remainder and dividend. The saturation
            // guard puts the initial remainder below the divisor.
            assign division_high =
                       request_fixed ? {19'b0, lhs_magnitude[31 : 16]} : 35'b0;
            assign division_low = request_fixed
                                      ? {2'b0, lhs_magnitude[15 : 0], 16'b0}
                                      : {2'b0, lhs_magnitude};
            assign request_cycles = saturate ? 6'd0 : iteration_cycles;
            assign product = fixed_product
                                 ? {product_high[15 : 0], work_low[31 : 16]}
                                 : integer_product;
            assign next_completed = finishing || early_complete;
            assign next_result = early_complete ? clamped : held_result;
            always @(posedge clk)
                if (req_ready && req_valid)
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
    endgenerate

    always @(posedge clk)
    begin
        if (reset)
        begin
            cycles_remaining <= 6'd0;
            completed <= 1'b0;
            result <= 32'b0;
        end
        else
        begin
            completed <= next_completed;
            result <= next_result;
            if (idle)
            begin
                if (req_valid)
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
                        work_high <=
                            quotient_bit ? {3'b0, step_sum[31 : 0]} : partial;
                        work_low <= {2'b0, work_low[30 : 0], quotient_bit};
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
endmodule
