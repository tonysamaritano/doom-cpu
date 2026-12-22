"""Check every reachable counter in the pipelined arithmetic unit."""

import argparse
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from check_coverage import main as check_coverage


def stable_bits():
    # The concurrent arithmetic profile has no iterative request interface.
    yield "req_ready"
    yield "done"
    yield from (f"result[{bit}]" for bit in range(32))

    # Booth encoding appends a zero below bit 0 and duplicates the sign bit
    # above bit 31. The last digit's two upper bits match. It cannot select 2A.
    yield "array_multiply.b[0]"
    yield "array_multiply.booth_digit[0].digit[0]"
    yield "array_multiply.booth_digit[16].twice"
    # Only multiply operations advance the multiplier, so their bit 2 is zero.
    yield "array_multiply.result_op[2]"
    yield "array_multiply.reduction[5].pipeline_register.held_op[2]"

    word = (1 << 64) - 1
    correction = sum(1 << (2 * digit) for digit in range(17))
    yield from (
        f"array_multiply.correction[{bit}]" for bit in range(64) if not correction & (1 << bit)
    )
    # Track where a row can contain a one. A sum needs any input bit to be
    # nonzero. A carry needs two and moves one bit left.
    rows = [(word << (2 * digit)) & word for digit in range(17)] + [correction]
    for stage in range(6):
        groups = len(rows) // 3
        compressed = []
        for group in range(groups):
            a, b, c = rows[3 * group : 3 * group + 3]
            prefix = f"array_multiply.reduction[{stage}].carry_save[{group}]"
            for operand, mask in zip("abc", (a, b, c)):
                yield from (
                    f"{prefix}.{operand}_row[{bit}]" for bit in range(64) if not mask & (1 << bit)
                )
            carry = (a & b) | (a & c) | (b & c)
            compressed.extend((a | b | c, (carry << 1) & word))
        rows = compressed + rows[3 * groups :]

    # The seed is at most 48 bits. Each row appends two quotient bits and
    # subtracts only a fitting nonnegative multiple from its trial remainder,
    # so its state can widen by at most two bits. Trial also pads bit 34.
    for bit in range(48, 64):
        yield f"array_divide.digit_seed[{bit}]"
        yield f"array_divide.retimed_preprocessing.held_seed[{bit}]"
    for row in range(16):
        width = min(64, 48 + 2 * row)
        prefix = f"array_divide.row[{row}]"
        for bit in range(width, 64):
            yield f"{prefix}.input_state[{bit}]"
            if row:
                yield f"{prefix}.pipeline_register.held_state[{bit}]"
        yield from (f"{prefix}.trial[{bit}]" for bit in range(width - 30, 35))
        yield from (f"{prefix}.next_remainder[{bit}]" for bit in range(width - 30, 32))
        yield from (f"{prefix}.output_state[{bit}]" for bit in range(width + 2, 64))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("inputs", type=Path, nargs="+")
    parser.add_argument("--rtl-sources", type=Path, required=True)
    args = parser.parse_args()
    try:
        check_coverage(
            args.output,
            [args.rtl_sources],
            args.inputs,
            ("line", "branch", "expr", "toggle"),
            stable_bits=((args.rtl_sources, bit) for bit in stable_bits()),
        )
    except (KeyError, OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
