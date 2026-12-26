"""Exercise the release NuttShell through the simulated serial terminal."""

from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_boot import check_image, require
from check_nuttx_serial import dialog, registers

ERASE = b"\x1b[K"
PROMPT = b"nsh> " + ERASE
EOL = b"\r\n"
LIMIT = 64  # LINE_MAX includes LF and NUL.


def session(version, marker):
    transcript = bytearray(EOL + b"NuttShell (NSH) NuttX-" + version + EOL)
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
    index = command.index("--stop-on-line") + 1
    turns, expected, handlers, (start, end) = session(version.encode(), command[index].encode())
    command[index] += "\r"
    tick = "nxsched_process_timer"
    missing = set([*handlers, tick]) - symbols.keys()
    require(not missing, f"Missing shell symbols: {sorted(missing)}")
    names = {symbols[name]: name for name in [*handlers, tick]}
    # NSH already queued the following prompt when the final LF reached the pin.
    trace = dialog(image, command, names, turns, expected, queued=PROMPT)
    if trace is None:
        return
    rows, stops, _ = trace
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


if __name__ == "__main__":
    _, version, base, size, objdump, path, *command = sys.argv[1:]
    image = Path(path)
    symbols = check_image(objdump, image, int(base, 0), int(size, 0))
    check(image, version, symbols, command)
