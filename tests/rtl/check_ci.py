"""Run the registered RTL providers, failing if a build produced no runnable tests."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys


def longest_solves(lines):
    # Yosys -t timestamps the start of a SAT call and the next log entry.
    # Each SAT pass has its own timeout. Only -verify decides proof success.
    longest = []
    start = None
    for line in lines:
        if "Executing SAT pass" in line:
            longest.append(0.0)
            start = None
        stamp = re.match(r"^\[([0-9]+\.[0-9]+)\]", line)
        if not stamp or not longest:
            continue
        now = float(stamp[1])
        if start is not None:
            longest[-1] = max(longest[-1], now - start)
        start = now if "Solving problem with" in line else None
    return longest


def main(ctest, selection, providers, proof_logs):
    if not providers:
        sys.exit("RTL CI has no registered simulation providers")

    expected = set(providers)
    command = [ctest, "-L", selection]
    tests = json.loads(subprocess.check_output([*command, "--show-only=json-v1"]))["tests"]
    discovered = set()
    for test in tests:
        properties = {p["name"]: p["value"] for p in test["properties"]}
        if not properties.get("DISABLED") and test.get("command"):
            discovered.update(properties.get("LABELS", []))
    missing = expected - discovered
    if missing:
        sys.exit("Missing runnable RTL tests for " + ", ".join(sorted(missing)))

    for log in proof_logs:
        with log.open(errors="replace") as source:
            for number, duration in enumerate(longest_solves(source), 1):
                if duration >= 1:
                    print(f"{log.parent.name} SAT pass {number} longest call {duration:.2f}s")

    print(
        f"RTL CI discovered {len(tests)} tests from {len(expected)} simulators and root checks",
        flush=True,
    )
    return subprocess.call([*command, "--no-tests=error", "--output-on-failure"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("ctest")
    parser.add_argument("selection")
    parser.add_argument("providers", nargs="+")
    parser.add_argument("--proof-logs", nargs="+", type=Path, default=[])
    sys.exit(main(**vars(parser.parse_args())))
