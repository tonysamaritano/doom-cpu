"""Record a fresh cached SoC replay with its exact simulator, inputs and frame history."""

import argparse
import csv
import json
from uuid import uuid4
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


def measure(result, display, short, receipt):
    hz, lcd, intervals = result
    if hz != 65000000 or lcd != (display == "lcd") or len(intervals) != (255 if short else 5025):
        raise ValueError("Unexpected clock, display or replay length")
    clocks = sum(i.clocks for i in intervals)
    retired = sum(i.retired for i in intervals)
    cadence = sum(i.cadence for i in intervals)
    receipt.update(
        cpu_hz=hz,
        clocks=clocks,
        retired=retired,
        cadence_clocks=cadence,
        late_frames=[i.frame for i in intervals if i.cadence * 35 > hz],
    )

    if short:
        actual = (clocks, retired, cadence)
        receipt["pins_match"] = actual == OPENING[display]
        if not receipt["pins_match"]:
            raise ValueError(
                f"Changed {display} clocks, retirement or cadence: "
                f"{actual}, expected {OPENING[display]}"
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

    receipt = dict(
        version=1,
        simulation=True,
        mode=mode,
        display=args.display,
        requested=5026,
        short=args.short,
        invocation_sources=invocation_sources(),
    )
    args.output.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=args.output) as directory:
        staging = Path(directory)
        frames = staging / "frames.csv"
        metrics = staging / "metrics.csv"
        outputs = [frames, metrics] if args.profile else [frames]
        command = [args.sim, mode, args.guest, args.reference, *outputs]
        if args.short:
            command.append("--short")
        try:
            receipt["input_sha256"] = inputs()
            model = subprocess.check_output([args.sim, "--model"], text=True).strip().split()
            receipt["model"] = model
            if not model or ("ENABLE_LCD=1" in model) != lcd:
                raise ValueError("Simulator does not match the requested display")
            expected = struct.unpack("<5026I", files["digests"].read_bytes())
            subprocess.run(command, check=True, stderr=subprocess.PIPE, text=True)
            after = inputs()
            if after != receipt["input_sha256"]:
                receipt["final_input_sha256"] = after
                raise ValueError("A benchmark input changed during replay")
            with frames.open(encoding="ascii", newline="") as stream:
                if args.profile:
                    with metrics.open(encoding="ascii", newline="") as data:
                        result = tp1_profile.report(stream, data, expected)
                else:
                    result = frame_times.report(stream, expected)
            receipt["frames"] = len(result[2]) + 1
            measure(result, args.display, args.short, receipt)
        except (
            KeyboardInterrupt,
            ValueError,
            struct.error,
            csv.Error,
            OSError,
            subprocess.CalledProcessError,
        ) as error:
            receipt.update(status="failed", error=str(error) or type(error).__name__)
            if isinstance(error, subprocess.CalledProcessError) and error.stderr:
                (staging / "simulator.log").write_text(error.stderr)
                print(error.stderr, file=sys.stderr)
            receipt["output_sha256"] = {p.name: file_digest(p) for p in staging.iterdir()}
            (staging / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
            failed = args.output / f"failed-{uuid4().hex}"
            staging.replace(failed)
            print(f"Failed replay saved in {failed}", file=sys.stderr)
            raise
        receipt.update(status="passed", output_sha256={p.name: file_digest(p) for p in outputs})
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
