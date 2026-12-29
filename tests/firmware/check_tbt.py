"""Drive physical button levels and compare the resulting TFT writes to the host renderer."""

import csv
import io
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_flash import shell_override
from check_nuttx_telnet import PROMPT, require
from check_stream import OPENING, picture, startup, symbols_for


def check_uac(images):
    # Independently check the physical layout before using the host frames
    # as the panel oracle. A moving HUD must not displace the metal jambs.
    progress = series(images, "boot")
    cells = [165 * 320 + 69 + 9 * i + i // 2 for i in range(20)]
    on, off = progress[-1][cells[0]], progress[0][cells[0]]
    require(on != off, "Invisible load indicator")
    for n, page in enumerate(progress):
        require(
            [page[x] for x in cells] == [on] * n + [off] * (20 - n),
            f"Wrong boot progress at cell {n}",
        )
    closed, *motion = hangar(images)
    for page in motion:
        for y in range(26, 170):
            row = y * 320
            require(
                closed[row : row + 64] == page[row : row + 64]
                and closed[row + 256 : row + 320] == page[row + 256 : row + 320],
                "Hangar frame moved",
            )
    # The original center of the door must travel upwards before
    # disappearing. Check a wide strip through the UAC logo.
    stripe = closed[100 * 320 + 64 : 100 * 320 + 256]
    offsets = [image.find(stripe) for image in (closed, *motion)]
    visible = [x for x in offsets if x >= 0]
    require(
        len(visible) > 2 and offsets[-1] == -1 and visible == sorted(set(visible), reverse=True),
        "Door did not lift",
    )


def series(pages, prefix):
    return [pages[key] for key in sorted(pages) if key.startswith(prefix + ".")]


def hangar(pages):
    return series(pages, "hangar")


def render(preview):
    stream = io.BytesIO(subprocess.check_output([preview]))
    ui = stream.readline().decode().strip()
    require(ui in ("CLASSIC", "FOUNDRY", "UAC"), "Unknown launcher")
    palette = struct.unpack("<256H", stream.read(512))
    images = {}
    while line := stream.readline():
        name = line.decode().strip()
        image = stream.read(64000)
        require(name and name not in images and len(image) == 64000, f"Invalid frame {name}")
        if ui != "CLASSIC":
            require(255 not in image, f"Unpainted pixels on {name}")
        images[name] = image
    if ui == "UAC":
        require((palette[0], palette[1], palette[4]) == (0x0041, 0xE7BE, 0xFDA8), "UAC colors")
        check_uac(images)
    elif ui == "FOUNDRY":
        require(
            (palette[236], palette[242], palette[244]) == (0xEA02, 0xFE46, 0xFF99), "Foundry colors"
        )
    else:
        require((palette[0], *palette[-3:]) == (0x2124, 0xF77C, 0xE266, 0x9DFA), "TBT colors")
    pages = {name: picture("tft", image, palette) for name, image in images.items()}
    require(len(set(pages.values())) == len(pages), "Repeated launcher page")
    return ui, pages


def reference(preview):
    ui, pages = render(preview)
    pins = Path(__file__).with_name(f"tbt_{ui.lower()}.txt")
    expected = {
        name: int(value, 16) for name, value in map(str.split, pins.read_text().splitlines())
    }
    require(pages.keys() == expected.keys(), f"Changed pages: {pages.keys() ^ expected.keys()}")
    for name, digest in pages.items():
        require(digest == expected[name], f"{ui} {name} TFT {digest:08x} != {expected[name]:08x}")
    return pages


def boot(root, guest, preview):
    pages = reference(preview)
    runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        trace = Path(tmp) / "events.csv"
        # present() waits for LCD_IDLE before emitting the page number.
        run = subprocess.run(
            [
                runner,
                "--console",
                guest,
                "--preload",
                "--events",
                trace,
                "0",
                "--stop-on-line",
                "TBT 0\r",
                "--cycles",
                "150000000",
            ],
            cwd=root / "arty-console-preload-rom",
            stdout=subprocess.PIPE,
            check=True,
        )
        require(run.stdout.startswith(b"TBT 0\r\n"), "No Home prompt")
        with trace.open() as file:
            frames = [
                int(row["value"]) for row in csv.DictReader(file) if row["event"] == "tft_end"
            ]
    expected = [startup("tft"), *series(pages, "boot")[::5], pages["play"]]
    require(frames == expected, f"Wrong Home frames {frames} vs {expected}")
    print("Boot to Home TFT", expected)


def monitor_taps(pins):
    # Offsets from the first DETAILS prompt. Allow two complete measurement
    # windows, freeze, tour all available pages, then run for one more window.
    for start, key in (
        (200_000, 1),
        (44_100_000, 1),
        (52_800_000, 64),
        (61_600_000, 64),
        (70_400_000, 64),
        (79_200_000, 64),
        (92_800_000, 1),
        (119_800_000, 4),
    ):
        pins.extend([f"{start} {key}", f"{start + 2_300_000} 0"])


def check_monitor(frames):
    require(len(frames) == 10, f"Unexpected monitor refresh count: {frames}")
    warmup, first, second, held, kernel, io, power, again, restart, live = frames
    require(held == again, "Page navigation changed the held sample")
    require(warmup == restart, "Resume reused an old counter window")
    require(len({warmup, first, second, held, kernel, io, power, live}) == 8, "Stale monitor page")


def exercise(root, guest, runner, address, pages, shell):
    dashboard = "reset" in pages
    monitor = dashboard and not shell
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
            if page == 3 and monitor:
                monitor_taps(pins)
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
        limit = 369_000_000 if monitor else 220_000_000 if dashboard else 150_000_000
        run = subprocess.run(
            command + ["--cycles", str(limit)],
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
    before_shell = [int(close, 16)] * (2 if dashboard else 1) + [int(init, 16)]
    require(calls[: len(before_shell)] == before_shell, "Shell started before display release")
    frames = [int(row["value"]) for row in rows if row["event"] == "tft_end"]
    expected = [startup("tft")]
    expected.extend(series(pages, "boot")[::5])
    last = None
    for n, _ in route:
        page = ("play", "info", "shell", "details")[n]
        if last:
            expected.extend(series(pages, f"pan.{last}.{page}"))
        expected.append(pages[page])
        if n == 3 and monitor:
            # Both copies of DETAILS must match the host, including palette
            # restoration after the last live update.
            start = len(expected)
            end = frames.index(pages[page], start)
            check_monitor(frames[start:end])
            expected.append(pages[page])
            frames = frames[:start] + frames[end:]
        last = page
    if dashboard and not shell:
        expected.extend(hangar(pages))
    expected.append(pages["terminal"] if shell else OPENING["tft"])
    require(frames[: len(expected)] == expected, f"Panel mismatch: {frames} vs {expected}")
    require(
        all(row["value"] == "1" for row in rows if row["event"] == "stream_present"),
        "Unexpected network frame",
    )
    if shell == "sleep":
        require(
            frames == expected + [pages["play"]]
            and b"TBT HOME\r\n" + PROMPT in run.stdout
            and run.stdout.endswith(b"\nAWAKE\r\n"),
            "Menu blocked on foreground command",
        )
    elif shell:
        require(
            b"\nTBT-OK\r\n" in run.stdout
            and run.stdout.endswith(b"\nPARTIAL\r\n")
            and frames == expected + [pages["play"]]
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
    if len(sys.argv) == 3 and sys.argv[1] == "--preview":
        reference(Path(sys.argv[2]))
        sys.exit(0)
    if len(sys.argv) == 5 and sys.argv[1] == "--boot":
        boot(*map(Path, sys.argv[2:]))
        sys.exit(0)
    dump, root, guest, preview = map(Path, sys.argv[1:])
    runner = root / "arty-console-stream-tft-sim/app/arty_game_sim"
    pages = reference(preview)
    symbols = symbols_for(dump, guest)
    shell_override(root, guest, runner)
    for shell in ("sleep", "partial", None):
        exercise(root, guest, runner, symbols, pages, shell)
