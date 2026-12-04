`include "risc_doom_muldiv_ops.vh"

// The RD32IM integer unit accepts one request and pulses done with its result.
// Shared reset cancels pending work. Inputs may change after acceptance.
module risc_doom_muldiv
    (input wire clk, reset,
     input wire req_valid,
     output wire req_ready,
     input wire [2 : 0] op,
     input wire [31 : 0] lhs, rhs,
     output wire done,
     output reg [31 : 0] result);

    reg [5 : 0] cycles_remaining;
    reg divide, select_high, negate_result, completed;
    reg [31 : 0] operand, work_high, work_low;

    wire idle = cycles_remaining == 6'd0;
    assign req_ready = !reset && idle;
    assign done = !reset && completed;

    wire request_remainder =
             op == `RISC_DOOM_MULDIV_REM || op == `RISC_DOOM_MULDIV_REMU;
    wire request_divide = request_remainder || op == `RISC_DOOM_MULDIV_DIV ||
                          op == `RISC_DOOM_MULDIV_DIVU;
    wire signed_division =
             op == `RISC_DOOM_MULDIV_DIV || op == `RISC_DOOM_MULDIV_REM;
    // The low product is identical for signed and unsigned operands.
    wire signed_rhs = signed_division || op == `RISC_DOOM_MULDIV_MULH;
    wire signed_lhs = signed_rhs || op == `RISC_DOOM_MULDIV_MULHSU;
    wire negative_lhs = signed_lhs && lhs[31];
    wire negative_rhs = signed_rhs && rhs[31];
    wire opposite_signs = negative_lhs ^ negative_rhs;
    wire divide_by_zero = request_divide && rhs == 32'b0;
    wire [31 : 0] rhs_magnitude = negative_rhs ? -rhs : rhs;

    // Multiplication shifts the running product right after adding one
    // partial product. Division shifts a dividend bit into the remainder
    // and subtracts the divisor when it fits, sharing the same adder.
    wire [31 : 0] partial =
                      divide ? {work_high[30 : 0], work_low[31]} : work_high;
    wire [31 : 0] addend = operand & {32{divide || work_low[0]}};
    wire [32 : 0] step_sum = {1'b0, partial} + {1'b0, addend} + {32'b0, divide};
    wire quotient_bit = work_high[31] || step_sum[32];

    // Negating a double-word product carries into the high word exactly
    // when the low word is zero.
    wire [31 : 0] magnitude = select_high ? work_high : work_low;
    wire negate_carry = divide || !select_high || work_low == 32'b0;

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
            completed <= 1'b0;
            if (idle)
            begin
                if (req_valid)
                begin
                    divide <= request_divide;
                    select_high <= request_divide ? request_remainder
                                                  : op != `RISC_DOOM_MULDIV_MUL;
                    // A zero divisor leaves every quotient bit set.
                    negate_result <= request_remainder
                                         ? negative_lhs
                                         : opposite_signs && !divide_by_zero;
                    operand <= request_divide ? ~rhs_magnitude : rhs_magnitude;
                    work_high <= 32'b0;
                    work_low <= negative_lhs ? -lhs : lhs;
                    // The final cycle registers the result after 32 iterations.
                    cycles_remaining <= 6'd33;
                end
            end
            else
            begin
                cycles_remaining <= cycles_remaining - 1'b1;
                if (cycles_remaining == 6'd1)
                begin
                    result <= negate_result
                                  ? (~magnitude + {31'b0, negate_carry})
                                  : magnitude;
                    completed <= 1'b1;
                end
                else if (divide)
                begin
                    work_high <= quotient_bit ? step_sum[31 : 0] : partial;
                    work_low <= {work_low[30 : 0], quotient_bit};
                end
                else
                begin
                    work_high <= step_sum[32 : 1];
                    work_low <= {step_sum[0], work_low[31 : 1]};
                end
            end
        end
    end
endmodule
