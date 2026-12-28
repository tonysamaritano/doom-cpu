"""Bound one openXC7 route. The pinned launcher execs nextpnr in place."""

from pathlib import Path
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
    sys.exit(route(int(sys.argv[1]), sys.argv[2:]))
