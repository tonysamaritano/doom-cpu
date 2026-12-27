"""Exercise the release NuttShell through the simulated serial terminal."""

from collections import Counter
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_context, check_image, require
from check_nuttx_serial import (
    check_bursts,
    dialog,
    registers,
    run_script,
    script_text,
    wire_events,
)

ERASE = b"\x1b[K"
PROMPT = b"nsh> " + ERASE
EOL = b"\r\n"
LIMIT = 64  # LINE_MAX includes LF and NUL.


def greeting(version):
    return EOL + b"NuttShell (NSH) NuttX-" + version + EOL


def terminal_marker(command):
    index = command.index("--stop-on-line") + 1
    marker = command[index].encode()
    command[index] += "\r"
    return marker


def session(version, marker):
    transcript = bytearray(greeting(version))
    turns = []
    handlers = ["rd32_serial_capture", "nsh_main", "nsh_session"]

    def send(line, reply=b"", *, handler=None, echo=None, wait=PROMPT):
        if wait is None:
            previous, data = turns.pop()
            turns.append((previous, data + line + b"\r"))
        else:
            turns.append((wait, line + b"\r"))
        transcript.extend(PROMPT + (line if echo is None else echo) + EOL)
        if reply:
            transcript.extend(reply + EOL)
        if handler:
            handlers.append(handler)

    def say(text, **kwargs):
        send(b"echo " + text, text, handler="cmd_echo", **kwargs)

    # The first two commands arrive back to back as soon as the ROM hands off.
    say(b"0123456789abcdef" * 3, wait=b"")
    last = b"abcdefghijklmnopqrst"
    say(last, wait=None)
    require(len(turns[0][1]) == 80, "Wrong handoff burst")
    send(
        b"uname -srm",
        b"NuttX " + version + b" rd32i",
        handler="cmd_uname",
        wait=EOL + last + EOL + PROMPT,
    )
    send(b"usleep 20000", handler="cmd_usleep")
    send(b"dmesg", handler="cmd_dmesg")
    send(b"no-such-cmd", b"nsh: no-such-cmd: command not found")
    send(b'echo "word   pair"', b"word   pair", handler="cmd_echo")
    send(b"echo ab\bc", b"ac", handler="cmd_echo", echo=b"echo ab\b" + ERASE + b"c")
    send(b"")

    # Start another paste while the longest valid echo is still on the wire.
    longest = b"x" * (LIMIT - 2 - len(b"echo "))
    say(longest)
    output_end = len(transcript) - len(EOL)
    say(b"burst-a", wait=EOL + longest[:8])
    say(b"burst-b", wait=None)
    say(b"burst-c", wait=None)
    # A full fragment or several must never execute a prefix or a suffix.
    full = b"echo " + longest + b"x"
    send(full, b"Line too long", echo=full + ERASE, wait=EOL + b"burst-c" + EOL + PROMPT)
    send(2 * full + b"echo bad", b"Line too long", echo=2 * (full + ERASE) + b"echo bad")
    # A received 0xff must never turn into readline's EOF (-1).
    send(b"\xff", b"nsh: \xff: command not found")
    say(b"after-byte")
    say(b"a\xffb")
    say(b"after-word")
    send(full + b"\xff", b"Line too long", echo=full + ERASE + b"\xff")

    # With a fresh boot, the first background sh is task 2. NSH replaces
    # $! on the next foreground command, so keep using the reported PID.
    send(b"sleep 4 &", b"sh [2:100]", handler="sh_main")
    handlers.extend(("nsh_session", "cmd_sleep"))
    send(b"echo $!", b"2", handler="cmd_echo")
    send(b"kill -0 2", handler="cmd_kill")
    send(b"echo $?", b"0", handler="cmd_echo")
    send(b"kill 2", handler="cmd_kill")
    handlers.append("nxsched_release_tcb")
    send(b"kill -0 2", b"nsh: kill: no such task: 2", handler="cmd_kill")
    send(b"echo $?", b"1", handler="cmd_echo")
    send(b"echo $?", b"0", handler="cmd_echo")
    say(marker)
    return turns, bytes(transcript), handlers, (output_end - len(longest), output_end)


def check(image, version, symbols, command):
    turns, expected, handlers, (start, end) = session(version.encode(), terminal_marker(command))
    tick = "nxsched_process_timer"
    missing = set([*handlers, tick]) - symbols.keys()
    require(not missing, f"Missing shell symbols: {sorted(missing)}")
    names = {symbols[name]: name for name in [*handlers, tick]}
    # NSH already queued the following prompt when the final LF reached the pin.
    trace = dialog(image, command, names, turns, expected, queued=PROMPT)
    if trace is None:
        return
    rows, stops, _ = trace
    first = next(int(r["count"]) for r in rows if r["event"] == "rx_pop")
    pushes = [int(r["count"]) for r in rows if r["event"] == "rx_push"]
    margin = pushes[registers(image)["IRQ_UART_RX_DEPTH"] - 1] - first
    require(margin > 0, "First read missed the handoff deadline")
    print(f"First read {first}, margin to FIFO capacity {margin} clocks")
    retired = [(names[int(r["pc"])], int(r["count"])) for r in rows if r["event"] == "retire"]
    require(
        [name for name, t in retired if name != tick] == handlers, "Unexpected command dispatch"
    )
    times = dict(retired)
    sleep, wake = times["cmd_usleep"], times["cmd_dmesg"]
    ticks = sum(name == tick and sleep < t < wake for name, t in retired)
    hz = registers(image)["IRQ_TIMER_HZ"]
    require(ticks >= 2 and wake - sleep >= hz // 50, "Short sleep")
    lifetime = times["nxsched_release_tcb"] - times["cmd_sleep"]
    require(0 < lifetime < 4 * hz, "Background sleep expired before termination")
    overlap = sum(
        r["event"] == "rx_push" and stops[start] < int(r["count"]) < stops[end - 1] for r in rows
    )
    require(overlap > 0, "No input while NSH printed the response")
    print(f"RTL {ticks} ticks over sleep, {overlap} arrivals during echo")


def game(image, version, symbols, command, case):
    """Exercise the registered entry and real task teardown with a small payload."""
    marker = terminal_marker(command)
    turns = []
    expected = bytearray(greeting(version.encode()))
    refusal = b"Reboot to run Doom again"
    startup = case == "nsh-game-startup"
    playing = case == "nsh-game-playing"
    error = case == "nsh-game-error"
    failed_return = case == "nsh-game-return"

    def send(line, *replies, after=None):
        turns.append((after or PROMPT, line + b"\r"))
        if not after:
            expected.extend(PROMPT)
        for text in (line, *replies):
            expected.extend(text + EOL)

    if startup or playing:
        send(b"doom &", b"doom [2:100]", PROMPT + b"Starting")
        if playing:
            expected.extend(b"Playing" + EOL)
            send(b"doom", refusal, after=b"Playing" + EOL)
            send(b"echo $?", b"1")
            send(b"uptime", b"started=1 playing=1 owner=2 releases=0 foreign=0")
            send(b"kill 2")
        else:
            send(b"kill -9 2", after=b"Starting" + EOL)
        send(b"usleep 20000")
    else:
        if error or failed_return:
            select = b"uptime return" if failed_return else b"uptime"
            send(select, b"started=0 playing=0 owner=0 releases=0 foreign=0")
        send(b"doom", b"Starting", b"Playing")
        if failed_return:
            expected.extend(b"Returning failure" + EOL)
        send(b"echo $?", b"1" if error or failed_return else b"0")

    phase = b"0" if startup else b"1"
    released = b"started=1 playing=" + phase + b" owner=0 releases=1 foreign=0"
    send(b"uptime", released)
    send(b"doom", refusal)
    send(b"echo $?", b"1")
    send(b"uptime", released)
    send(b"ls /", b"/:", b" dev/")
    send(b"dmesg")
    send(b"echo " + marker, marker)

    pcs = {}
    if "--console" in command:
        names = [
            "doom_main",
            "doom_stack_start",
            "doom_run",
            "doom_release",
            "doom_stack_intact",
            "__wrap__exit",
        ]
        missing = set(names) - symbols.keys()
        require(not missing, f"Missing game lifetime symbols {sorted(missing)}")
        pcs = {symbols[name]: name for name in names}
    path = image.with_stem("nuttx-" + case)
    trace = dialog(path, command, pcs, turns, expected, queued=PROMPT)
    if trace:
        rows, _, _ = trace
        calls = [pcs[int(r["pc"])] for r in rows if r["event"] == "retire"]
        rejected = ["doom_main", "__wrap__exit"]
        wanted = ["doom_main", "doom_stack_start", "doom_run"] + (rejected if playing else [])
        wanted += ["__wrap__exit", "doom_release", "doom_stack_intact", *rejected]
        require(calls == wanted, f"Unexpected game lifetime events {calls}")


def game_stack(image, version, symbols, command, case):
    """Exercise the registered game stack with a fault selected by uptime."""
    mode = case.removeprefix("nsh-game-")
    path = image.with_stem("nuttx-" + case)
    select = b"uptime " + mode.encode()
    empty = b"started=0 playing=0 owner=0 releases=0 foreign=0"
    if mode == "deep":
        # A store below scratch is fatal. Stop at the low console report.
        address = registers(image)["SCRATCH_BASE"] - 4
        pc = symbols["below_stack"]
        line = f"Trap cause=00000007 value={address:08x} PC={pc:08x}"
        command[command.index("--stop-on-line") + 1] = line
        turns = [(PROMPT, select + b"\r"), (PROMPT, b"doom\r")]
        output, rows = run_script(path, command, [symbols["doom_run"]], script_text(turns))
        expected = greeting(version.encode()) + PROMPT + select + EOL + empty + EOL
        require(
            output == expected + PROMPT + b"doom" + EOL + line.encode() + b"\n",
            "Wrong fault",
        )
        if rows is not None:
            path_taken = [
                (r["event"], int(r["pc"]))
                for r in rows
                if r["event"] == "retire" or (r["event"] == "trap" and r["value"] == "7")
            ]
            require(
                path_taken == [("retire", symbols["doom_run"]), ("trap", pc)],
                "Expected one store fault in the game below scratch",
            )
        return

    commands = [select, b"doom", b"echo $?"]
    replies = [empty + EOL]
    calls = ["__wrap_cmd_uptime"]
    if mode == "retry":
        # A usage error must leave the reserved stack free for the first
        # real launch, which we then fail inside NuttX task creation.
        commands[:0] = [b"doom x", b"echo $?"]
        replies[:0] = [b"Usage: doom" + EOL, b"1" + EOL]
        calls[:0] = ["doom_main", "__wrap__exit", "cmd_echo"]
        commands.extend([b"doom", b"echo $?"])
        replies.extend([b"nsh: doom: command not found" + EOL, b"1" + EOL])
        calls.append("cmd_echo")
    calls.extend(["doom_main", "doom_stack_start"])
    if mode == "missing":
        replies.append(b"Doom needs its scratch stack" + EOL)
        calls.append("__wrap__exit")
    else:
        replies.append(b"Starting" + EOL + b"Playing" + EOL)
        calls.extend(["doom_run", "__wrap__exit", "doom_release", "doom_stack_intact"])
    commands.append(b"dmesg")
    replies.append(b"0" + EOL if mode == "retry" else b"1" + EOL)
    replies.append(b"Doom stack overflow" + EOL if mode in ("guard", "guard-high") else b"")
    calls.extend(["cmd_echo", "cmd_dmesg"])

    def check(*actual):
        require(list(actual) == replies, f"Wrong {mode} replies {actual!r}")

    fixture(path, version, symbols, command, commands, calls, check)


def writers(image, version, symbols, command):
    # Start from reset so PID 3 is a writer blocked on the full TX ring.
    marker = terminal_marker(command)
    start = b"help -v &"
    stop = b"usleep 1000 ; kill 3"
    wait = b"usleep 200000"
    burst = b"\r".join([start] * 5 + [stop, wait, b"echo NSH-OK", b""])
    turns = [
        (b"nsh> ", burst),
        (EOL + b"NSH-OK" + EOL + PROMPT, b"help -v\r"),
        (PROMPT, b"echo " + marker + b"\r"),
    ]

    def output(data):
        header = greeting(version.encode())
        for pid in range(2, 7):
            header += PROMPT + start + EOL + f"sh [{pid}:100]".encode() + EOL
        header += PROMPT + stop + EOL
        footer = PROMPT + b"echo " + marker + EOL + marker + EOL
        require(data.startswith(header) and data.endswith(footer), "Bad shell startup or reply")
        boundary = PROMPT + b"echo NSH-OK" + EOL + b"NSH-OK" + EOL + PROMPT + b"help -v" + EOL
        mixed, _, report = data[len(header) : -len(footer)].partition(boundary)
        require(
            report.startswith(b"NSH command forms:") and b"Builtin Apps:" in report,
            "No foreground help after kill",
        )

        # Writes from different tasks interleave, including the echoed input.
        # All four survivors must print every line. Account for every byte
        # using the foreground report and a single interrupted prefix.
        complete = PROMPT + wait + EOL + 4 * report
        extra = len(mixed) - len(complete)
        require(0 < extra < len(report), "Expected a partially printed report")
        require(Counter(mixed) == Counter(complete + report[:extra]), "Wrong concurrent output")
        for line in report.splitlines(keepends=True):
            require(mixed.count(line) >= 4, f"Missing help line {line!r}")
        print(f"Four complete {len(report)}-byte reports plus {extra} bytes before termination")

    calls = {"sh_main": 5, "cmd_kill": 1, "nxsched_release_tcb": 5, "cmd_echo": 2}
    pcs = {symbols[name]: name for name in calls}
    trace = dialog(image.with_stem(image.stem + "-writers"), command, pcs, turns, output, PROMPT)
    if trace:
        rows, _, _ = trace
        counts = Counter(pcs[int(r["pc"])] for r in rows if r["event"] == "retire")
        require(counts == calls, f"Unexpected writer lifetime events {counts}")


def reset(image, version, symbols, command):
    marker = terminal_marker(command)
    rtl = "--console" in command
    child = b'sh -c "help -v"'
    pending = child + b"\recho STALE\r"
    heading = b"NSH command forms:"
    commands = [b"kill -0 2", child, b"echo " + marker]
    script = f"{PROMPT.hex()} {pending.hex()}\n"
    if rtl:
        script += f"{heading.hex()} reset\n"
    for i, line in enumerate(commands):
        # The interpreter supplies the uninterrupted control. Both commands
        # in the initial paste must complete before probing the child's PID.
        wait = EOL + b"STALE" + EOL + PROMPT if not rtl and i == 0 else PROMPT
        script += f"{wait.hex()} {line.hex()}0d\n"

    startup = ["_start", "nsh_main"]
    release = ["__wrap__exit", "nxsched_release_tcb"]
    names = startup + ["cmd_kill", "sh_main", *release, "cmd_echo"]
    pcs = {symbols[name]: name for name in names}
    path = image.with_stem(image.stem + "-reset")
    output, rows = run_script(path, command, pcs, script)
    banner = greeting(version.encode())
    prefix = banner + PROMPT + child + EOL
    probe = PROMPT + commands[0] + EOL + b"nsh: kill: no such task: 2" + EOL
    before, _, after = output.partition(probe + PROMPT + child + EOL)
    footer = PROMPT + commands[-1] + EOL + marker + EOL
    require(after.endswith(footer), "Shell did not recover")
    report = after[: -len(footer)]
    require(
        report.startswith(heading) and b"Builtin Apps:" in report and PROMPT not in report,
        "Missing help after child probe",
    )
    if not rtl:
        require(
            before == prefix + report + PROMPT + b"echo STALE" + EOL + b"STALE" + EOL,
            "Bad uninterrupted command sequence",
        )
        return

    interrupted = prefix + heading
    require(
        before == interrupted + banner and b"STALE" not in output,
        "Reset left stale output or lost the new greeting",
    )
    edges = [i for i, row in enumerate(rows) if row["event"] == "reset"]
    require(len(edges) == 1, "Expected exactly one reset")
    edge = edges[0]
    initial, restarted = rows[:edge], rows[edge + 1 :]
    require(
        initial
        and restarted
        and initial[-1]["event"] == "tx_end"
        and initial[-1]["count"] == rows[edge]["count"],
        "Reset missed the stop boundary",
    )
    require(int(restarted[0]["count"]) < int(rows[edge]["count"]), "Timer did not restart")
    regs = registers(image)
    # Use the sampled hardware occupancy as an independent check on tx_push.
    queued = int(rows[edge]["value"])
    require(0 < queued <= regs["IRQ_UART_TX_DEPTH"], "Expected queued TX data at reset")
    tail = report[len(heading) : len(heading) + queued]

    def epoch(events, bursts, data, extra, expected, *, reset=False):
        _, pushes, pops, _ = wire_events(events, b"".join(bursts), data, extra, complete_tx=reset)
        check_bursts(regs, pushes, pops, bursts)
        calls = [pcs[int(row["pc"])] for row in events if row["event"] == "retire"]
        require(calls == expected, f"Unexpected command lifetime across reset {calls}")

    epoch(initial, [pending], interrupted, tail, startup + ["sh_main"], reset=True)
    epoch(restarted, [line + b"\r" for line in commands], output[len(interrupted) :], PROMPT, names)
    print(f"RTL reset interrupted a live child with {queued} TX bytes queued")


def fixture(image, version, symbols, command, commands, calls, check_replies):
    marker = terminal_marker(command)
    lines = [*commands, b"echo " + marker]
    turns = [(PROMPT, line + b"\r") for line in lines]

    def output(data):
        banner, *responses = data.split(PROMPT)
        require(banner == greeting(version.encode()), "Bad shell greeting")
        require(len(responses) == len(lines), "Unexpected prompt count")
        replies = []
        for line, response in zip(lines, responses, strict=True):
            require(response.startswith(line + EOL), f"Missing command echo {line!r}")
            replies.append(response[len(line) + len(EOL) :])
        require(replies.pop() == marker + EOL, "Missing final reply")
        check_replies(*replies)

    calls = ["nsh_main", *calls, "cmd_echo"]
    pcs = {symbols[name]: name for name in calls}
    trace = dialog(image, command, pcs, turns, output, PROMPT)
    if trace:
        rows, _, _ = trace
        retired = [pcs[int(row["pc"])] for row in rows if row["event"] == "retire"]
        require(retired == calls, f"Unexpected shell dispatch {retired}")


def stack(image, version, symbols, command):
    def measurements(line):
        match = re.fullmatch(rb"shell=(\d+)/(\d+) child=(\d+)/(\d+) exits=(\d+)\r\n", line)
        require(match, "Missing stack measurements")
        return tuple(map(int, match.groups()))

    def check_depths(first, direct, child, last):
        require(
            direct == child
            and direct.startswith(b"NSH command forms:")
            and b"Builtin Apps:" in direct,
            "Incomplete help command",
        )
        start, size, *empty = measurements(first)
        used, capacity, sh_used, sh_capacity, exits = measurements(last)
        require(empty == [0, 0, 0] and exits == 1, "Expected one completed child")
        require(size == capacity and 0 < start <= used < size, "Invalid shell stack use")
        require(0 < sh_used < sh_capacity, "Invalid child stack use")
        print(f"Stack bytes: shell {used}/{size}, sh {sh_used}/{sh_capacity}")

    commands = [b"uptime", b"help -v", b'sh -c "help -v"', b"uptime"]
    calls = ["__wrap_cmd_uptime", "sh_main", "__wrap_up_release_stack", "__wrap_cmd_uptime"]
    fixture(image, version, symbols, command, commands, calls, check_depths)


def assertion(image, version, symbols, command):
    def check_report(initial, context, status, log, echo, reread):
        require(not initial, "RAM log was not empty before the assertion")
        require(context.endswith(b"\n") and b"\r" not in context, "Bad register dump terminator")
        check_context(context[:-1].decode("ascii").split("\n"), symbols)
        require(status == b"1" + EOL and echo == b"live" + EOL, "Wrong child status or reply")
        require(log == reread, "Assertion report did not survive the next command")
        source = Path(__file__).with_name("nuttx_nsh-assert.c")
        condition = "argc == 0"
        statements = enumerate(source.read_text().splitlines(), 1)
        line = next(n for n, text in statements if text.strip() == f"ASSERT({condition});")
        message = (
            f"Assertion failed {condition}: at file: /tests/firmware/{source.name}:{line} "
            f"task: sh process: sh {symbols['sh_main']:#x}"
        )
        release, _, report = log.partition(EOL)
        require(
            re.fullmatch(
                rf"Current Version: NuttX  {re.escape(version)} [0-9a-f]+ rd32i",
                release.decode("ascii"),
            ),
            "Wrong release in RAM log",
        )
        require(report == message.encode() + EOL, "Incorrect assertion source or child identity")

    commands = [b"dmesg", b'sh -c "sleep 1"', b"echo $?", b"dmesg", b"echo live", b"dmesg"]
    calls = [
        "cmd_dmesg",
        "sh_main",
        "__wrap_cmd_sleep",
        "__assert",
        "_assert",
        "up_dump_register",
        "__wrap__exit",
        "nxsched_release_tcb",
        "cmd_echo",
        "cmd_dmesg",
        "cmd_echo",
        "cmd_dmesg",
    ]
    fixture(image, version, symbols, command, commands, calls, check_report)


if __name__ == "__main__":
    case, version, base, size, objdump, path, *command = sys.argv[1:]
    image = Path(path)
    symbols = check_image(objdump, image, int(base, 0), int(size, 0))
    tests = {
        "nsh": check,
        "nsh-writers": writers,
        "nsh-reset": reset,
        "nsh-stack": stack,
        "nsh-assert": assertion,
    }
    if case == "handoff":
        # Keep the trace separate from any game sessions on this guest.
        check(image.with_name("handoff.bin"), version, symbols, command)
    elif case in (
        "nsh-game-retry",
        "nsh-game-guard",
        "nsh-game-guard-high",
        "nsh-game-missing",
        "nsh-game-deep",
    ):
        game_stack(image, version, symbols, command, case)
    elif case in (
        "nsh-game",
        "nsh-game-error",
        "nsh-game-return",
        "nsh-game-startup",
        "nsh-game-playing",
    ):
        game(image, version, symbols, command, case)
    else:
        tests[case](image, version, symbols, command)
