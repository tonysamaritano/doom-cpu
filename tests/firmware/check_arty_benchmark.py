"""Record a fresh cached SoC replay with its exact simulator, inputs and frame history."""

import argparse
import csv
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from benchmark_receipt import file_digest, invocation_sources, publish

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "sim/arty_game"))
import frame_times
import tp1_profile

# UART clocks, retired instructions, cadence clocks over the 255 opening intervals.
OPENING = {
    "headless": (235021106, 85733825, 235021106),
    "lcd": (385057994, 85771223, 386527524),
}


def measure(result, display, short):
    hz, lcd, intervals = result
    if hz != 65000000 or lcd != (display == "lcd") or len(intervals) != (255 if short else 5025):
        raise ValueError("Unexpected clock, display or replay length")
    clocks = sum(i.clocks for i in intervals)
    retired = sum(i.retired for i in intervals)
    cadence = sum(i.cadence for i in intervals)
    if short and (clocks, retired, cadence) != OPENING[display]:
        raise ValueError(
            f"Changed {display} clocks, retirement or cadence: "
            f"{(clocks, retired, cadence)}, expected {OPENING[display]}"
        )
    return dict(
        cpu_hz=hz,
        clocks=clocks,
        retired=retired,
        cadence_clocks=cadence,
        late_frames=[i.frame for i in intervals if i.cadence * 35 > hz],
    )


def replay(args):
    lcd = args.display == "lcd"
    mode = "--demo1-profile" if args.profile else "--demo1-timed"
    files = {
        "simulator": args.sim,
        "guest": args.guest,
        "boot": Path("boot.mem"),
        "digests": args.reference / "hashes.bin",
    }
    if lcd:
        files["palette"] = args.reference / "palettes.bin"

    def inputs():
        return {key: file_digest(path) for key, path in files.items()}

    hashes = inputs()
    model = subprocess.check_output([args.sim, "--model"], text=True).strip().split()
    if not model or ("ENABLE_LCD=1" in model) != lcd:
        raise ValueError("Simulator does not match the requested display")
    expected = struct.unpack("<5026I", files["digests"].read_bytes())
    sources = invocation_sources()
    args.output.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=args.output) as directory:
        staging = Path(directory)
        frames = staging / "frames.csv"
        metrics = staging / "metrics.csv"
        outputs = [frames, metrics] if args.profile else [frames]
        command = [args.sim, mode, args.guest, args.reference, *outputs]
        if args.short:
            command.append("--short")
        subprocess.run(command, check=True)
        if inputs() != hashes:
            raise ValueError("A benchmark input changed during replay")
        with frames.open(encoding="ascii", newline="") as stream:
            if args.profile:
                with metrics.open(encoding="ascii", newline="") as data:
                    result = tp1_profile.report(stream, data, expected)
            else:
                result = frame_times.report(stream, expected)
        receipt = dict(
            version=1,
            simulation=True,
            model=model,
            mode=mode,
            display=args.display,
            frames=len(result[2]) + 1,
            requested=5026,
            input_sha256=hashes,
            invocation_sources=sources,
            output_sha256={path.name: file_digest(path) for path in outputs},
            **measure(result, args.display, args.short),
        )
        publish(staging, args.output, receipt)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("sim", "guest", "reference", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("display", choices=OPENING)
    parser.add_argument("--short", action="store_true")
    parser.add_argument("--profile", action="store_true")
    try:
        replay(parser.parse_args())
    except (ValueError, struct.error, csv.Error, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Replay failed: {error}\n")
