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
    reg divide, select_high, negate_division, completed;
    reg [32 : 0] operand;
    reg [34 : 0] work_high;
    reg [33 : 0] work_low;
    reg previous_multiplier_bit;

    wire idle = cycles_remaining == 6'd0;
    assign req_ready = !reset && idle;
    assign done = !reset && completed;

    // Internal op bits select divide, remainder and unsigned division.
    wire request_divide = op[2];
    wire request_remainder = op[1];
    wire signed_division = !op[0];
    wire negative_lhs = signed_division && lhs[31];
    wire negative_rhs = signed_division && rhs[31];
    wire [31 : 0] rhs_magnitude = negative_rhs ? -rhs : rhs;

    wire signed_lhs =
             op == `RISC_DOOM_MULDIV_MULH || op == `RISC_DOOM_MULDIV_MULHSU;
    wire signed_rhs = op == `RISC_DOOM_MULDIV_MULH;

    // A Booth digit uses two new multiplier bits and the previous pair's
    // upper bit. The sign-extended final pair handles unsigned multipliers
    // with their most significant bit set.
    wire [2 : 0] booth_digit = {work_low[1 : 0], previous_multiplier_bit};
    wire booth_once = booth_digit[1] ^ booth_digit[0];
    wire booth_twice = !booth_once && (booth_digit[2] ^ booth_digit[1]);
    wire booth_negate = booth_digit[2];
    wire [34 : 0] multiplicand = {{2{operand[32]}}, operand};
    wire [34 : 0] booth_term =
                      (multiplicand & {35{booth_once}}) |
                      ({multiplicand[33 : 0], 1'b0} & {35{booth_twice}});
    wire [34 : 0] partial = divide ? {3'b0, work_high[30 : 0], work_low[31]}
                                   : work_high;
    // The carry-in completes two's complement for division and negative digits.
    wire [34 : 0] booth_addend = booth_term ^ {
        35
        {
            booth_negate
        }
    };
    wire [34 : 0] addend = divide ? {3'b0, operand[31 : 0]} : booth_addend;
    wire [34 : 0] step_sum = partial + addend + {34'b0, divide || booth_negate};
    wire quotient_bit = work_high[31] || step_sum[32];
    wire [31 : 0] division_magnitude =
                      select_high ? work_high[31 : 0] : work_low[31 : 0];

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
                    work_high <= 35'b0;
                    if (request_divide)
                    begin
                        select_high <= request_remainder;
                        negate_division <=
                            request_remainder
                                ? negative_lhs
                                : (negative_lhs ^ negative_rhs) && rhs != 32'b0;
                        operand <= {1'b0, ~rhs_magnitude};
                        work_low <= {2'b0, (negative_lhs ? -lhs : lhs)};
                        cycles_remaining <= 6'd33;
                    end
                    else
                    begin
                        select_high <= op != `RISC_DOOM_MULDIV_MUL;
                        operand <= {signed_lhs && lhs[31], lhs};
                        work_low <= {{2{signed_rhs && rhs[31]}}, rhs};
                        previous_multiplier_bit <= 1'b0;
                        cycles_remaining <= 6'd18;
                    end
                end
            end
            else
            begin
                cycles_remaining <= cycles_remaining - 1'b1;
                if (cycles_remaining == 6'd1)
                begin
                    if (divide)
                        result <= negate_division ? -division_magnitude
                                                  : division_magnitude;
                    else
                        result <= select_high
                                      ? {work_high[29 : 0], work_low[33 : 32]}
                                      : work_low[31 : 0];
                    completed <= 1'b1;
                end
                else if (divide)
                begin
                    work_high <=
                        quotient_bit ? {3'b0, step_sum[31 : 0]} : partial;
                    work_low <= {2'b0, work_low[30 : 0], quotient_bit};
                end
                else
                begin
                    work_high <= {{2{step_sum[34]}}, step_sum[34 : 2]};
                    work_low <= {step_sum[1 : 0], work_low[33 : 2]};
                    previous_multiplier_bit <= work_low[1];
                end
            end
        end
    end
endmodule
