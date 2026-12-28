"""Only the session's two entry points may cross into the deferred application."""

import re
import subprocess
import sys


def symbols(objdump, objects):
    return subprocess.check_output([objdump, "-t", *objects], text=True)


def check(objdump, objects):
    early = [obj for obj in objects if not obj.endswith(".deferred.o")]
    late = [obj for obj in objects if obj.endswith(".deferred.o")]
    table = symbols(objdump, late)
    if any(obj.endswith("/game_heap.o") for obj in early):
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
    shared = definitions & refs
    if not allowed <= shared:
        sys.exit("Missing session entry points")
    conflicts = sorted(shared - allowed)
    if conflicts:
        sys.exit("Early reference to deferred application: " + ", ".join(conflicts))
    print(f"Checked {len(definitions)} deferred symbols against {len(refs)} references")


if __name__ == "__main__":
    check(sys.argv[1], sys.argv[2:])
