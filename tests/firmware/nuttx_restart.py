"""Check both sides of New Game using command cutoffs measured on each model."""

import re
import subprocess
from itertools import groupby

from check_nuttx_boot import require
from check_nuttx_doom import HOLD_TICS, QUIT_LEVELS

FIRE, USE, FORWARD, BACK, LEFT, RIGHT, MENU, MAP = 1, 2, 4, 16, 32, 64, 128, 256
SELECT = FIRE | RIGHT
NEW_GAME = (MENU, 0, FIRE, 0, FIRE, 0, SELECT)
WALK = FORWARD | LEFT | FIRE


def schedule(hz, case):
    # Times are relative to the status bar message. The two cached links
    # run the same script. Their level loads last longer than the interpreter's.
    leading = ((300, BACK | USE), (350, 0), (385, MAP), (425, 0), (460, MAP))
    edges = [(ms * hz // 1000, mask) for ms, mask in leading]
    levels = (
        WALK,
        WALK,
        FIRE | FORWARD,
        0,
        *NEW_GAME,
        SELECT,
        FIRE,
        FIRE,
        FIRE,
        FIRE,
        FIRE,
        0,
        WALK,
        FORWARD,
        0,
        *NEW_GAME,
        SELECT,
    )
    # The second load starts a new clock. Move its trailing commands one
    # timer sample earlier on the interpreter, away from a command cutoff.
    tail = (0, *QUIT_LEVELS)
    lead = 0 if case == "cached" else hz // 100
    edges.extend(
        (1 + hz // 2 + i * HOLD_TICS * hz // 35, mask)
        for i, mask in enumerate(levels)
        if not i or levels[i - 1] != mask
    )
    edges.extend(
        (1 + hz // 2 - lead + i * HOLD_TICS * hz // 35, mask)
        for i, mask in enumerate(tail, len(levels))
    )
    if case == "cached":
        # Confirm and release Use during the first load. On the second
        # load, split the two reads of the Right release across the flush.
        edges.extend([(89_700_000, SELECT | USE), (90_750_000, SELECT), (187_386_000, FIRE)])
    else:
        edges.append((184_390_000 if case == "during" else 184_850_000, FIRE))
    return sorted(edges)


def clock_watch(objdump, image):
    # console_game starts with input.clock.deadline. Observe its low word
    # in the interpreter without modifying the game or its timer hook.
    table = subprocess.check_output([objdump, "-t", image.with_suffix(".elf")], text=True)
    hits = re.findall(r"^([0-9a-f]+) l\s+O \.bss\s+\w+ game$", table, re.M)
    require(len(hits) == 1, "Missing game clock")
    return hits[0] + ":4"


def interpreter_loads(log, epoch, hz):
    writes = re.findall(
        r"^WATCH frame=\d+ step=(\d+) pc=(0x\w+) address=0x\w+ width=4 value=0x(\w+)$",
        log,
        re.M,
    )
    require(len(writes) >= 2 and int(writes[0][2], 16) == 0, "Missing clock initialization")
    start_pc = writes[1][1]
    require(int(writes[1][2], 16) == epoch, "Different initial epoch")
    loads = []
    count = phase = last = 0
    for step, pc, value in writes[1:]:
        now, deadline = int(step), int(value, 16)
        if pc == start_pc:
            require(0 <= now - deadline < hz // 10000, "Old clock epoch")
            if count:
                loads.append((count, last, deadline))
            epoch, phase = deadline, 0
        else:
            count += 1
            phase += 1
            require(deadline == epoch + (phase * hz + 34) // 35, "Wrong command deadline")
            last = now
    return loads


def cached_loads(calls, epoch, hz):
    loads = []
    commands = 0
    start = None
    for t, name in calls:
        if name == "console_advance":
            commands += 1
            phase = commands - (loads[-1][0] if loads else 0)
            error = (t - epoch) * 35 - phase * hz
            require(0 <= error < hz // 10, "Wrong cached command cutoff")
        elif name == "G_DoLoadLevel" and commands:
            require(start is None, "Repeated load before input reset")
            start = t
        elif name == "rd32_buttons_flush" and start is not None:
            loads.append((commands, start, t))
            epoch = t
            start = None
    return loads


def commands(case, epoch, hz, reads, edges, calls, log):
    loads = cached_loads(calls, epoch, hz) if calls else interpreter_loads(log, epoch, hz)
    require(len(loads) == 2, "Expected two New Game clock restarts")
    (_, start, finish), (_, later, reset) = loads
    if case == "cached":
        pulse = [(t, mask) for t, mask in edges if start < t < finish]
        require([m for _, m in pulse] == [SELECT | USE, SELECT], "Use tap outside load")
        samples = [m for t, m in reads if pulse[0][0] < t < finish]
        require(
            samples[:4] == [SELECT | USE] * 2 + [SELECT] * 2,
            "Use not pressed and released during load",
        )
    release = [t for t, mask in edges if later < t < reset and mask == FIRE]
    require(len(release) == 1, "Right release outside load")
    released = [t for t, mask in reads if t >= release[0] and mask == FIRE]
    require(len(released) >= 2, "Missing Right release reads")
    first, second = released[:2]
    require(first < reset and (second < reset) == (case == "during"), "Wrong side of input reset")

    # All stable levels in this script have two reads. A command consumes
    # the last confirmed level at its deadline. Loads discard queued taps
    # and take one fresh snapshot before starting a new 35 Hz clock.
    confirmed = []
    for mask, group in groupby(reads, key=lambda r: r[1]):
        times = [t for t, _ in group]
        require(len(times) >= 2 and times[1] - times[0] >= hz // 200, "Unconfirmed input")
        confirmed.append((times[1], mask))
    require([m for _, m in confirmed] == [m for _, m in edges], "Missing pin level")
    require([m for _, m in confirmed[-2:]] == [FIRE, 0], "Missing Quit")
    masks, snapshots = [], {}
    index = 1
    held = 0

    def extend(at, base, offset):
        tic, phase = divmod((at - base) * 35, hz)
        require(min(phase, hz - phase) > hz // 100, "Ambiguous cutoff")
        # A release straddling the flush can precede the very first command.
        require(
            offset + tic > len(masks) or tic == 0 and offset == len(masks), "Overlapping commands"
        )
        masks.extend([held] * (offset + tic - len(masks)))

    for end, begin, flush in loads:
        offset = len(masks)
        while confirmed[index][0] < begin:
            at, mask = confirmed[index]
            extend(at, epoch, offset)
            held = mask
            index += 1
        require(len(masks) + 1 == end and held == SELECT, "Wrong New Game command")
        masks.append(held)
        while confirmed[index][0] < flush:
            held = confirmed[index][1]
            index += 1
        snapshots[end] = held
        epoch = flush
    offset = len(masks)
    for at, mask in confirmed[index:-1]:
        extend(at, epoch, offset)
        held = mask
    return masks, snapshots


def coverage(native, loads):
    rows = [tuple(map(int, fields.split())) for fields, _ in native]
    first, second = loads
    require(any(r[3] < 0 and r[6] & USE for r in rows[:first]), "No Back and Use")
    require(any(r[17] for r in rows[:first]), "Map never opened")
    require(not any(r[6] & USE for r in rows[first:]), "Old Use command after New Game")
    for tic in loads:
        before, after = rows[tic - 1], rows[tic]
        for i in (7, 8, 10, 12, 14):
            require(before[i] != rows[0][i], "No movement or shot before New Game")
        require(
            after[7:10] == rows[0][7:10] and after[11:15] == rows[0][11:15], "Level did not reset"
        )
        require(after[5] < 0 and after[6] == 0, "Wrong selection command")
    # Both skill selections trigger the same turn. Only the held state
    # after the load and the absolute game tic are allowed to differ.
    require(rows[first][3:] == rows[second][3:], "Different restart state")
    require(rows[first + 1][5] < 0 and rows[second + 1][5] == 0, "Wrong Right release")
    release = next(i for i in range(first, second) if not rows[i][1] & FIRE)
    require(not any(r[6] & FIRE for r in rows[first:release]), "Menu fired the weapon")
    require(
        rows[release][12] == rows[0][12] and rows[second - 1][12] == rows[0][12] - 1,
        "Expected one shot after releasing Fire",
    )
