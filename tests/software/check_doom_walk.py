"""Pin the live native renderer to an independent RD32IMD NuttX walk."""

import hashlib
from random import Random
import subprocess
import sys


# Include the initial frame before the first live command. Keep the state
# separate so a renderer regression cannot be mistaken for an input error.
STATE = "39f74c5857a537ec9d17689ebe3d5712b5003c467b7d8e1b7be5818571527995"
PICTURES = "a79e29ebae3d96c1d8d6f5dbcf72e7bc00aa17399b380fa183f4330ab93ba1e5"


def walk():
    """Return one held mask per tic. Seed 3 exercises both renderer edges."""
    fire, use, forward, pause, back, left, right, menu, automap = (1 << i for i in range(9))
    movement = [forward, forward, forward, forward | left, forward | right, left, right, back, 0]
    rng = Random(3)
    masks = []
    while len(masks) < 600:
        action = rng.random()
        duration = rng.randrange(2, 9)
        if action < 0.06:
            masks.extend([pause, 0, 0, pause, 0])
        elif action < 0.12:
            masks.extend([menu, 0, 0, menu, 0])
        elif action < 0.18:
            masks.extend([automap, 0, forward, forward, automap, 0])
        else:
            held = rng.choice(movement) | rng.choice([0, 0, fire, use])
            masks.extend([held] * duration)
    return masks[:598] + [0, 0]


def render_walk(binary, wad, frequency, masks, *, loads=None):
    """Render each command. A load maps its tic to the held mask after setup."""
    loads = loads or {}
    commands = [
        f"{mask}:{loads[tic]}\n" if tic in loads else f"{mask}\n"
        for tic, mask in enumerate(masks, 1)
    ]
    output = subprocess.run(
        [binary, wad, frequency, "--walk"],
        input="".join(commands),
        stdout=subprocess.PIPE,
        text=True,
        check=True,
    ).stdout
    rows = [line[2:] for line in output.splitlines() if line.startswith("T ")]
    if len(rows) != len(masks) + 1:
        raise ValueError(f"Expected startup and {len(masks)} tics, got {len(rows)} rows")
    frames = []
    for tic, (row, mask) in enumerate(zip(rows, [0, *masks])):
        fields, digest = row.rsplit(" ", 1)
        if not fields.startswith(f"{tic} {loads.get(tic, mask)} {tic + 1} "):
            raise ValueError(f"Unexpected command at tic {tic}: {row}")
        frames.append((fields, int(digest, 16)))
    return frames


def native_trace(binary, wad, frequency):
    frames = render_walk(binary, wad, frequency, walk())
    state = hashlib.sha256()
    pictures = hashlib.sha256()
    for fields, digest in frames:
        state.update((fields + "\n").encode("ascii"))
        pictures.update(digest.to_bytes(4, "little"))
    if state.hexdigest() != STATE:
        raise ValueError(f"Command or game state changed ({state.hexdigest()})")
    if pictures.hexdigest() != PICTURES:
        raise ValueError(f"Indexed pictures changed ({pictures.hexdigest()})")
    return frames


if __name__ == "__main__":
    frames = native_trace(*sys.argv[1:])
    # A millisecond clock exposes cumulative rounding of the 35 Hz deadlines.
    native_trace(*sys.argv[1:3], "1000")
    print(f"Matched {len(frames)} native states and indexed pictures")
