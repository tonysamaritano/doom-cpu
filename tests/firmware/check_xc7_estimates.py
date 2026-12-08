"""Check that the final history rung and its reference have the same xc7 estimates."""

import argparse

from microarch_sweep import xc7_estimates


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("top")
    parser.add_argument("reference")
    parser.add_argument("rung")
    args = parser.parse_args()

    reference = xc7_estimates(args.reference, args.top)
    rung = xc7_estimates(args.rung, args.top)
    if not all(reference.values()) or rung != reference:
        parser.error(f"Expected matching positive Yosys estimates, got {reference} and {rung}")

    print(f"Reference and final rung have matching Yosys xc7 estimates {reference}")


if __name__ == "__main__":
    main()
