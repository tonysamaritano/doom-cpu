"""Check both UART directions concurrently, including binary and repeated prompts."""

from pathlib import Path
import subprocess
import sys


def check(engine, simulator, image):
    script = image.with_suffix(f".{engine}.dialog")
    options = ["--dialog", script, "--stop-on-line", "OK"]
    if engine == "functional":
        command = [
            simulator,
            "--profile",
            "rd32imd-console",
            *options,
            "--max-steps",
            "1200000",
            image,
        ]
    else:
        command = [simulator, "--console", image, *options, "--cycles", "3000000"]

    def run(text, error=None):
        script.write_text(text)
        result = subprocess.run(command, capture_output=True, timeout=15)
        if error:
            if not result.returncode or error not in result.stderr:
                raise ValueError(f"Expected {error!r}, got {result.stderr!r}")
        elif result.returncode or result.stdout != expected:
            raise ValueError(f"Incorrect duplex transcript {result.stdout!r}, {result.stderr!r}")

    prompt = b">> "
    up = bytes(range(256))
    down = up[::-1]
    expected = b"U" + prompt + up + prompt + down + b"\nOK\n"
    first = f"- 55\n{prompt.hex()} {up.hex()}\n"
    both = first + f"{prompt.hex()} {down.hex()}\n"
    run(first + "00 41\n", b"Overlapping UART burst")
    run(both + "1122 55\n", b"Incomplete UART dialog")
    run(both + "4f4b0a 55\n", b"Incomplete UART dialog")
    run(both + "00 1\n", b"Invalid UART dialog")
    run(both + "- 55\n", b"Invalid UART dialog")
    run(
        "- 55\nffff 42\n",
        b"UART marker timed out" if engine == "functional" else b"Console cycle limit reached",
    )
    run(both)


if __name__ == "__main__":
    check(sys.argv[1], sys.argv[2], Path(sys.argv[3]))
