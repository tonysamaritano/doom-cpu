"""Keep direct DDR launch distinct from a verified serial upload."""

import subprocess
import sys


def check(simulator, image, loader, jump):
    marker = b"DDR preloaded, upload skipped\n"

    def run(rom, *args, error=None):
        result = subprocess.run(
            [simulator, "--console", *args, "--stop-on-line", "OK", "--cycles", "100000"],
            cwd=rom,
            capture_output=True,
        )
        if error:
            if result.returncode != 1 or error not in result.stderr or result.stdout:
                raise ValueError(f"Expected {error!r} from {args}: {result}")
        elif result.returncode or result.stdout != b"OK\n" or result.stderr.count(marker) != 1:
            raise ValueError(f"Missing preloaded timer result: {result}")

    run(jump, image, "--preload")
    run(jump, "--preload", error=b"Usage:")
    run(jump, image, "--preload", "--preload", error=b"Usage:")
    run(jump, image, error=b"CPU halted")
    run(loader, image, "--preload", error=b"Console cycle limit reached")


if __name__ == "__main__":
    check(*sys.argv[1:])
