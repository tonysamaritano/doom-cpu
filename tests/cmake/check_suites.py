"""Check test registration across root, subdirectories and built simulators."""

import json
import os
import subprocess
import sys

suites = set(sys.argv[2:]) | {"local-only"}
timed = set(os.environ["DOOM_CPU_TIMED_LABELS"].split(","))
inventory = subprocess.check_output([sys.argv[1], "--show-only=json-v1"])
missing = []
unbounded = []
for test in json.loads(inventory)["tests"]:
    properties = {p["name"]: p["value"] for p in test["properties"]}
    labels = properties.get("LABELS", [])
    if not suites.intersection(labels):
        missing.append(test["name"])
    if timed.intersection(labels) and properties.get("TIMEOUT", 0) <= 0:
        unbounded.append(test["name"])
if missing:
    sys.exit("Assign a CI suite or local-only at test registration: " + ", ".join(sorted(missing)))
if unbounded:
    sys.exit("Set a positive CTest TIMEOUT for: " + ", ".join(sorted(unbounded)))
