"""Run the registered RTL providers, failing if a build produced no runnable tests."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys


def longest_solve(log):
    # Yosys -t timestamps the start of a SAT call and the next log entry.
    # Use this only for diagnostics. Yosys -verify decides proof success.
    longest = 0
    start = None
    with log.open(errors="replace") as source:
        for line in source:
            stamp = re.match(r"^\[([0-9]+\.[0-9]+)\]", line)
            if not stamp:
                continue
            now = float(stamp[1])
            if start is not None:
                longest = max(longest, now - start)
                start = None
            if "Solving problem with" in line:
                start = now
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
        duration = longest_solve(log)
        if duration >= 1:
            print(f"{log.parent.name} longest SAT call {duration:.2f}s")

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
