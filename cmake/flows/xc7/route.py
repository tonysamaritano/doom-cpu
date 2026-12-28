"""Bound one openXC7 route. The pinned launcher execs nextpnr in place."""

import os
from pathlib import Path
import re
import subprocess
import sys


def route(seconds, command):
    log = Path("route.log")
    prior = log.stat().st_mtime_ns if log.exists() else None
    try:
        return subprocess.run(command, timeout=seconds).returncode
    except subprocess.TimeoutExpired:
        seed = command[command.index("--seed") + 1] if "--seed" in command else "default"
        last = "no new route log"
        if log.exists() and log.stat().st_mtime_ns != prior:
            lines = log.read_text(errors="replace").rstrip().splitlines()
            if lines:
                last = lines[-1]
        sys.exit(f"{Path.cwd().name} seed {seed} timed out after {seconds}s. {last}")


if __name__ == "__main__":
    # A longer deadline must not invalidate an already routed design.
    limit = os.environ.get("DOOM_CPU_XC7_ROUTE_TIMEOUT", "3600")
    if not re.fullmatch("[1-9][0-9]*", limit):
        sys.exit("DOOM_CPU_XC7_ROUTE_TIMEOUT must be a positive whole number of seconds")
    sys.exit(route(int(limit), sys.argv[1:]))
