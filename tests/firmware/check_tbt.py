"""Drive physical button levels and compare the resulting TFT writes to host LVGL."""

import csv
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_flash import shell_override
from check_nuttx_telnet import PROMPT, require
from check_stream import OPENING, picture, startup, symbols_for


def reference(preview):
    frames = subprocess.check_output([preview])
    require(len(frames) == 512 + 5 * 64000, "Missing launcher page")
    palette = struct.unpack_from("<256H", frames)
    require((palette[0], *palette[-3:]) == (0x2124, 0xF77C, 0xE266, 0x9DFA), "TBT colors")
    pages = [picture("tft", frames[i : i + 64000], palette) for i in range(512, len(frames), 64000)]
    require(len(set(pages)) == 5, "Repeated launcher page")
    return pages


def exercise(root, guest, runner, address, pages, shell):
    # A held Select at boot and a short glitch must not launch or repeat.
    pins = ["initial 1", f"after {b'TBT 0'.hex()}", "100000 0", "2400000 64", "2410000 0"]
    # Arty BTN0..3 map to bits 0, 2, 6 and 5.
    if shell:
        route = [(0, 32), (2, 1)]
    else:
        route = [(0, 64), (1, 1), (3, 4), (1, 32), (0, 1)]
    for i, (page, key) in enumerate(route):
        if i:
            prompt = f"TBT {page}\r\n".encode()
            pins.append(f"after {prompt.hex()}")
        start = 100000 if i else 4600000
        pins.extend([f"{start} {key}", f"{start + 2300000} 0"])
    if shell:
        mark = b"usleep 350000" if shell == "sleep" else b"TBT-OK"
        pins.extend([f"after {mark.hex()}", "2000000 4", "4300000 0"])
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        script, trace, dialog = [Path(tmp) / name for name in ("buttons", "events.csv", "dialog")]
        script.write_text("\n".join(pins) + "\n")
        entry = address("remote_command")
        close = address("menu_close")
        init = address("nsh_initialize")
        command = [runner, "--console", guest, "--preload", "--pins", script]
        if shell:
            if shell == "sleep":
                turns = [(b"TBT 4", mark + b"\r"), (PROMPT, b"echo AWAKE\r")]
            else:
                turns = [(b"TBT 4", b"echo TBT-OK\recho PART"), (b"TBT HOME", b"IAL\r")]
            dialog.write_text("".join(f"{a.hex()} {b.hex()}\n" for a, b in turns))
            command += ["--dialog", dialog]
        command += ["--events", trace, ",".join((entry, close, init))]
        command += (
            ["--stop-on-line", "AWAKE\r" if shell == "sleep" else "PARTIAL\r"]
            if shell
            else ["--frame-pc", entry, "--stop-after-frames", "4"]
        )
        run = subprocess.run(
            command + ["--cycles", "110000000" if shell else "150000000"],
            cwd=root / "arty-console-preload-rom",
            capture_output=True,
        )
        if run.returncode:
            sys.stderr.buffer.write(run.stdout[-600:] + run.stderr[-600:])
        run.check_returncode()
        require(run.stdout.startswith(b"TBT 0\r\n"), "Unexpected launcher UART greeting")
        with trace.open() as file:
            rows = list(csv.DictReader(file))

    calls = [int(row["pc"]) for row in rows if row["event"] == "retire"]
    require(calls[:2] == [int(close, 16), int(init, 16)], "Shell started before display release")
    frames = [int(row["value"]) for row in rows if row["event"] == "tft_end"]
    expected = [startup("tft"), *(pages[n] for n, _ in route)]
    expected.append(pages[4] if shell else OPENING["tft"])
    require(frames[: len(expected)] == expected, f"Panel mismatch: {frames} vs {expected}")
    require(
        all(row["value"] == "1" for row in rows if row["event"] == "stream_present"),
        "Unexpected network frame",
    )
    if shell == "sleep":
        require(
            frames == expected + [pages[0]]
            and b"TBT HOME\r\n" + PROMPT in run.stdout
            and run.stdout.endswith(b"\nAWAKE\r\n"),
            "Menu blocked on foreground command",
        )
    elif shell:
        require(
            b"\nTBT-OK\r\n" in run.stdout
            and run.stdout.endswith(b"\nPARTIAL\r\n")
            and frames == expected + [pages[0]]
            and PROMPT in run.stdout,
            "NSH handoff failed",
        )
    else:
        require(
            b"ST_Init: Init status bar." in run.stdout
            and any(frame != OPENING["tft"] for frame in frames[len(expected) :]),
            "No E1M1 motion",
        )
    print("Shell" if shell else "Doom", "TFT digests", frames, flush=True)


if __name__ == "__main__":
    dump, root, guest, preview = map(Path, sys.argv[1:])
    runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
    pages = reference(preview)
    symbols = symbols_for(dump, guest)
    shell_override(root, guest, runner)
    for shell in ("sleep", "partial", None):
        exercise(root, guest, runner, symbols, pages, shell)
