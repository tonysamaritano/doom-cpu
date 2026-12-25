"""Check test registration across root, subdirectories and built simulators."""

import json
import subprocess
import sys

suites = set(sys.argv[2:]) | {"local-only"}
inventory = subprocess.check_output([sys.argv[1], "--show-only=json-v1"])
missing = [
    test["name"]
    for test in json.loads(inventory)["tests"]
    if not any(
        p["name"] == "LABELS" and suites.intersection(p["value"]) for p in test["properties"]
    )
]
if missing:
    sys.exit("Assign a CI suite or local-only at test registration: " + ", ".join(sorted(missing)))
