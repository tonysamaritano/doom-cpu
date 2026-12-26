"""Pin the live native renderer to an independent RD32IMD NuttX walk."""

import hashlib
from random import Random
import subprocess
import sys


# Include the initial frame before the first live command. Keep the state
# separate so a renderer regression cannot be mistaken for an input error.
STATE = "39f74c5857a537ec9d17689ebe3d5712b5003c467b7d8e1b7be5818571527995"
PICTURES = "a79e29ebae3d96c1d8d6f5dbcf72e7bc00aa17399b380fa183f4330ab93ba1e5"
# Derived from a separate capture of all indices and the active RGB888
# palette at each draw, including the initial frame.
LCD = "ed29049b65dff004569fa84ddc1c27c7da70bcc1ce9d19f7e577291ef4dd7047"
PICKUP_LCD = "25748af785bfeb127212511111c8f04435ad817f69bc879bf25e6518a10962af"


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


def pickup():
    # Turn right toward the health bonus, walk through it and coast.
    return [64] * 22 + [4] * 48 + [0] * 15


def render_console(binary, wad, frequency, masks, *, loads=None, lcd=False):
    """Render each command. A load maps its tic to the held mask after setup."""
    loads = loads or {}
    commands = [
        f"{mask}:{loads[tic]}\n" if tic in loads else f"{mask}\n"
        for tic, mask in enumerate(masks, 1)
    ]
    args = [binary, wad, frequency, "--walk"]
    if lcd:
        args.append("--lcd")
    output = subprocess.run(
        args,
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
    panels = []
    for line in output.splitlines():
        if line.startswith("P "):
            _, tic, palette, picture = line.split()
            if int(tic) != len(panels):
                raise ValueError(f"Unexpected display tic: {line}")
            panels.append((int(palette, 16), int(picture, 16)))
    if len(panels) != (len(frames) if lcd else 0):
        raise ValueError("Wrong native display count")
    return frames, panels


def render_walk(binary, wad, frequency, masks, *, loads=None):
    frames, _ = render_console(binary, wad, frequency, masks, loads=loads)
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


def check_display(panels, expected, bonus=()):
    digest = hashlib.sha256()
    for tic, (palette, picture) in enumerate(panels):
        if palette != (0xA84F2315 if tic in bonus else 0x5719C99F):
            raise ValueError(f"Wrong native palette at tic {tic}")
        digest.update(picture.to_bytes(4, "little"))
    if digest.hexdigest() != expected:
        raise ValueError(f"Native RGB565 pictures changed ({digest.hexdigest()})")


if __name__ == "__main__":
    frames = native_trace(*sys.argv[1:])
    states, panels = render_console(*sys.argv[1:], walk(), lcd=True)
    if states != frames:
        raise ValueError("Display reporting changed the native walk")
    check_display(panels, LCD)
    states, panels = render_console(*sys.argv[1:], pickup(), lcd=True)
    if [int(states[i][0].split()[11]) for i in (59, 60)] != [100, 101]:
        raise ValueError("Expected a health bonus at tic 60")
    check_display(panels, PICKUP_LCD, range(60, 66))
    # A millisecond clock exposes cumulative rounding of the 35 Hz deadlines.
    native_trace(*sys.argv[1:3], "1000")
    print(f"Matched {len(frames)} native states and pictures, plus {len(panels)} pickup pictures")
