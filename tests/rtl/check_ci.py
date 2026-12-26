"""Run the registered RTL providers, failing if a build produced no runnable tests."""

import json
import subprocess
import sys


def main(ctest, selection, *providers):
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

    print(
        f"RTL CI discovered {len(tests)} tests from {len(expected)} simulators and root checks",
        flush=True,
    )
    return subprocess.call([*command, "--no-tests=error", "--output-on-failure"])


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
