"""Exercise the production symbol check on tiny, real RD32I objects."""

from pathlib import Path
import subprocess
import sys
import tempfile


def exercise(checker, tools, work):
    def assemble(name, source):
        subprocess.run(
            [tools / "llvm-mc", "--triple=rd32i", "--filetype=obj", "-o", name],
            cwd=work,
            input=source,
            text=True,
            check=True,
        )

    def check(heap, owner, expected=None):
        result = subprocess.run(
            [
                sys.executable,
                "-I",
                "-B",
                checker,
                "--heap",
                heap,
                tools / "llvm-objdump",
                owner,
                "game.deferred.o",
            ],
            cwd=work,
            capture_output=True,
            text=True,
        )
        if expected is None:
            result.check_returncode()
        elif result.returncode != 1 or expected not in result.stderr:
            raise AssertionError(f"Expected {expected}, got {result}")

    entry = ".globl doom_run, doom_release, game_state\ndoom_run:\ndoom_release:\ngame_state:\n"
    imports = ".long doom_run, doom_release\n"
    assemble("game_heap.o", imports)
    for name in (
        "malloc",
        "free",
        "realloc",
        "calloc",
        "strdup",
        "memalign",
        "aligned_alloc",
        "strndup",
    ):
        assemble("game.deferred.o", entry + f".long {name}\n")
        check("system", "game_heap.o")
        for obj in ("game_heap.o", work / "game_heap.o"):
            check("private", obj, f"Game bypasses private heap: {name}")
    assemble("game.deferred.o", entry + ".long game_malloc\n")
    check("private", "game_heap.o")
    assemble("supervisor.o", imports + ".long game_state\n")
    for heap in ("private", "system"):
        check(
            heap, "supervisor.o", "Early reference to deferred application: game_state"
        )


if __name__ == "__main__":
    checker, tools, out = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        exercise(checker, tools, Path(tmp))
