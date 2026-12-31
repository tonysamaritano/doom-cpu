"""Only the session's game entry points may cross into the deferred application."""

import argparse
import re
import subprocess
import sys


def symbols(objdump, objects):
    return subprocess.check_output([objdump, "-t", *objects], text=True)


def check(objdump, objects, heap):
    early = [obj for obj in objects if not obj.endswith(".deferred.o")]
    late = [obj for obj in objects if obj.endswith(".deferred.o")]
    table = symbols(objdump, late)
    if heap == "private":
        imports = set(re.findall(r"\*UND\*\s+\w+ (\S+)$", table, re.MULTILINE))
        allocators = {
            "malloc",
            "free",
            "realloc",
            "calloc",
            "strdup",
            "memalign",
            "aligned_alloc",
            "strndup",
        }
        if forbidden := imports & allocators:
            sys.exit("Game bypasses private heap: " + ", ".join(sorted(forbidden)))
    definitions = {
        fields[-1]
        for line in table.splitlines()
        if len(fields := line.split()) >= 4
        and (fields[1] in ("g", "w") or fields[-3] == "*COM*")
        and fields[-3] != "*UND*"
    }
    refs = set(re.findall(r"\*UND\*\s+\w+ (\S+)$", symbols(objdump, early), re.MULTILINE))
    allowed = {"doom_run", "doom_release"}
    if any(obj.endswith("/heretic.deferred.o") for obj in late):
        allowed.add("heretic_run")
    shared = definitions & refs
    if not allowed <= shared:
        sys.exit("Missing session entry points")
    conflicts = sorted(shared - allowed)
    if conflicts:
        sys.exit("Early reference to deferred application: " + ", ".join(conflicts))
    print(f"Checked {len(definitions)} deferred symbols against {len(refs)} references")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--heap", choices=["private", "system"], required=True)
    parser.add_argument("objdump")
    parser.add_argument("objects", nargs="+")
    args = parser.parse_args()
    check(args.objdump, args.objects, args.heap)
