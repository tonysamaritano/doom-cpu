"""Cross-check passive event samples against the cached console timer guest."""

import csv
from pathlib import Path
import re
import subprocess
import sys


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check(simulator, image):
    header = image.with_name("soc.h").read_text()
    constants = dict(re.findall(r"^#define (\w+) \((\d+)\)$", header, re.M))
    entry = int(constants["ROM0_BASE"])
    pending = int(constants["IRQ_TIMER_BASE"]) + int(constants["IRQ_TIMER_PENDING"])
    counter = int(constants["IRQ_TIMER_BASE"]) + int(constants["IRQ_TIMER_COUNT_LO"])
    trace = image.with_suffix(".csv")

    def run(*options, frames=None, profile=()):
        result = subprocess.run(
            [
                simulator,
                "--console",
                image,
                *options,
                *(["--stop-on-line", "OK"] if frames is None else ["--stop-after-frames", frames]),
                "--cycles",
                "3000000",
                *profile,
            ],
            check=True,
            capture_output=True,
        )
        return result.stdout, result.stderr

    def reject(message, *options, **kwargs):
        try:
            run("--events", trace, *options, **kwargs)
        except subprocess.CalledProcessError as error:
            require(message in error.stderr, f"Unexpected failure: {error.stderr!r}")
        else:
            raise ValueError(f"Expected rejection of {options!r}")

    baseline = run()
    trace.write_text("Missing trace\n")
    invalid = b"Invalid event path or PC list"
    reject(invalid, f"{entry:x},{entry + 1:x}")
    reject(invalid, f"{entry:x}", "--frame-pc", f"{entry + 4:x}")
    reject(invalid, f"{entry:x}", "--frame-pc", f"{entry:x},0")
    require(trace.read_text() == "Missing trace\n", "Invalid arguments replaced the trace")
    reject(b"Frame PC never retired", "fffffffc", "--frame-pc", "fffffffc")
    pcs = f"{entry:x},{entry + 4:x}"
    require(run("--events", trace, pcs) == baseline, "Events changed the run")
    with trace.open() as source:
        ordinary = list(csv.DictReader(source))
    watched = run("--events", trace, pcs, "--frame-pc", f"{entry:x}")
    require(watched == baseline, "Observation changed UART or final simulator counters")
    with trace.open() as source:
        rows = list(csv.DictReader(source))
    require([r for r in rows if r["event"] != "frame"] == ordinary, "Frames changed other events")
    # The timer guest starts with 320 x 200 zero bytes. Hash little-endian words.
    digest = 2166136261 * pow(16777619, 320 * 200 // 4, 2**32) % 2**32
    [retirement] = [r for r in rows if r["event"] == "retire" and int(r["pc"]) == entry]
    [frame] = [r for r in rows if r["event"] == "frame"]
    require(frame == dict(retirement, event="frame", value=str(digest)), "Wrong frame sample")

    metrics = image.with_suffix(".metrics.csv")
    profile = ("--profile-pc", f"{entry:x}", metrics)
    observe = (pcs, "--frame-pc", f"{entry:x}")
    measured = run("--events", trace, *observe, profile=profile)
    require(measured == baseline, "Profiling changed console behavior")
    with metrics.open() as source:
        [sample] = csv.DictReader(source)
    require(int(sample["retired"]) == int(frame["retired"]), "Profile missed retirement")
    require(int(sample["commands"]) == 0, "Unexpected TP1 work")
    pins = image.with_suffix(".pins")
    pins.write_text("initial 0\n")
    prefix, log = run("--pins", pins, "--events", trace, *observe, frames="1", profile=profile)
    [epoch] = re.findall(rb"^pins epoch (\d+)$", log, re.M)
    require(int(sample["cpu"]) == int(epoch) + int(frame["count"]), "Wrong profile edge")
    require(not prefix, "Prefix ran into the timer report")
    with trace.open() as source:
        early = list(csv.DictReader(source))
    require(early == rows[: rows.index(frame) + 1], "Frame stop changed the prefix")
    with metrics.open() as source:
        require(list(csv.DictReader(source)) == [sample], "Frame stop changed profile")
    reject(b"Usage:", pcs, frames="1")
    for bad in ("0", "-1", "1x", "4294967296"):
        reject(b"Usage:", *observe, frames=bad)
    reject(b"Console cycle limit", *observe, frames="2")
    reject(b"Invalid profile", *observe, profile=("--profile-pc", "1", metrics))
    reject(b"Invalid profile", *observe, profile=("--profile-pc", f"{entry:x}", trace))
    reject(b"Profile PC never retired", *observe, profile=("--profile-pc", "fffffffc", metrics))
    counts = [int(row["count"]) for row in rows]
    require(counts == sorted(counts), "Timer samples out of order")

    def values(event, field):
        return [int(row[field]) for row in rows if row["event"] == event]

    for event in ("issue", "retire"):
        require(values(event, "pc") == [entry, entry + 4], f"Wrong {event} PCs")
    for issued, retired in zip(values("issue", "count"), values("retire", "count"), strict=True):
        require(issued < retired, "Issue must precede retirement")

    # Five rejected accesses, two masked deadlines in the past and one live deadline.
    causes = [5, 7, 7, 5, 5] + [0x8000000B] * 3
    require(values("trap", "value") == causes, "Wrong trap sequence")
    for cause, pc, resume in zip(causes, values("trap", "pc"), values("resume", "pc"), strict=True):
        require(resume == pc + (12 if cause in (5, 7) else 0), "Wrong first resumed PC")
    require(values("read", "value") == [pending, counter] * 3, "Missing or duplicate handler reads")
    # The pending read visits the same handler PC on all three interrupts.
    # Prove that the frame stop counts beyond the first match.
    handler = f"{values('read', 'pc')[0]:x}"
    run("--events", trace, handler, "--frame-pc", handler, frames="2")
    with trace.open() as source:
        first, second = [row for row in csv.DictReader(source) if row["event"] == "frame"]
    require(
        int(first["count"])
        < values("resume", "count")[-3]
        < int(second["count"])
        < values("resume", "count")[-2],
        "Did not stop at the second handler visit",
    )
    # The ISR copies COUNT_LO to COMPARE_LO before committing the high word.
    for count, parked in zip(
        values("read", "count")[1::2], values("resume", "deadline")[-3:], strict=True
    ):
        require(parked == (0xFFFFFFFF << 32) | count, "COUNT sample differs from guest read")
    [deadline] = values("deadline", "count")
    require(values("trap", "deadline")[-3:] == [0, 0, deadline], "Wrong active compare")
    require(
        deadline
        < values("trap", "count")[-1]
        < values("read", "count")[-1]
        < values("resume", "count")[-1],
        "Wrong live IRQ boundaries",
    )


if __name__ == "__main__":
    check(sys.argv[1], Path(sys.argv[2]))
