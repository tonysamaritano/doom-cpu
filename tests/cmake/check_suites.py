"""Check test registration across root, subdirectories and built simulators."""

import json
import subprocess
import sys

inventory = subprocess.check_output([sys.argv[1], "--show-only=json-v1"])
missing = [
    test["name"]
    for test in json.loads(inventory)["tests"]
    if not any(p["name"] == "LABELS" and p["value"] for p in test["properties"])
]
if missing:
    sys.exit("Assign a suite label at test registration: " + ", ".join(sorted(missing)))
