"""Compare the decoded LCD raster before and after a simulated console reset."""

import csv
from pathlib import Path
import re
import subprocess
import sys

COLORS = (0xFFFF, 0xFFE0, 0x07FF, 0x07E0, 0xF81F, 0xF800, 0x001F, 0)


def panel_digest(pixels):
    digest = 2166136261
    for rgb565 in pixels:
        digest = ((digest ^ rgb565) * 16777619) & 0xFFFFFFFF
    return digest


def bars():
    for row in range(240):
        for col in range(240):
            if not 30 <= row < 210:
                yield 0
                continue
            x, y = col * 320 // 240, (row - 30) * 200 // 180
            if x < 16 and y < 16:
                yield 0xFFFF if 4 <= x < 12 and 4 <= y < 12 else 0
            else:
                yield COLORS[x // 40]


def validate(trace, hz):
    with trace.open() as source:
        rows = list(csv.DictReader(source))
    [reset] = [i for i, r in enumerate(rows) if r["event"] == "reset"]
    digest = panel_digest(bars())
    settings = [("display_config", 0)]
    settings.extend(("palette", i << 16 | rgb) for i, rgb in enumerate(COLORS))
    settings.extend([("present", 0), ("display_idle", 1)])
    commands = {name for name, _ in settings} | {"present_busy"}
    for boot in (rows[:reset], rows[reset + 1 :]):
        bridge = [r for r in boot if r["event"] in commands]
        if [(r["event"], int(r["value"])) for r in bridge] != settings:
            raise ValueError(f"Wrong configuration, palette or presentation: {bridge[:12]}")
        present, idle = (int(r["count"]) for r in bridge[-2:])
        lcd = [r for r in boot if r["event"].startswith("lcd_")]
        expected = [
            "lcd_reset_n",
            "lcd_select",
            "lcd_sleep_out",
            "lcd_on",
            "lcd_clear",
            "lcd_pixels",
            "lcd_half_period",
            "lcd_end",
        ]
        if [r["event"] for r in lcd] != expected:
            raise ValueError(f"Wrong LCD sequence: {lcd[:10]}")
        if int(lcd[-1]["value"]) != digest or int(lcd[-2]["value"]) != 4:
            raise ValueError(f"Wrong RGB565 raster or pixel clock: {lcd[-2:]}")
        release, select, wake, on, clear, pixels, rate, end = [int(r["count"]) for r in lcd]
        report = next(int(r["count"]) for r in boot if r["event"] == "tx_push")
        if not present < release < select < wake < on < clear:
            raise ValueError("Wrong LCD setup timing")
        if not clear < pixels < rate == end < idle < report:
            raise ValueError("Wrong LCD timing relative to BARS")
        if min(select - release, on - wake) < hz * 120 // 1000:
            raise ValueError("Missing reset or sleep-out delay")
        if pixels - clear < 240 * 240 * 16 * 8 or end - pixels < 240 * 180 * 16 * 8:
            raise ValueError("Incomplete clear or picture")


def check(simulator, image, hz):
    dialog = image.with_suffix(".panel.dialog")
    trace = image.with_suffix(".panel.csv")
    entry = re.search(r"#define ROM0_BASE \((\d+)\)", image.with_name("soc.h").read_text())
    # Reset after the first S, before its newline. The next boot must
    # initialize the panel again without reporting a stale completion.
    dialog.write_text(f"{b'BARS'.hex()} reset\n")
    start = [simulator, "--console", image, "--preload", "--dialog", dialog]
    stop = ["--stop-on-line", "BARS", "--cycles", "80000000"]
    events = ["--events", trace, f"{int(entry[1]):x}"]
    result = subprocess.run(start + events + stop, capture_output=True, check=True)
    validate(trace, hz)
    plain = subprocess.run(start + stop, capture_output=True, check=True)
    if (
        result.stdout != b"BARSBARS\n"
        or result.stdout != plain.stdout
        or result.stderr != plain.stderr
    ):
        raise ValueError("Tracing changed the UART or simulator counters")


if __name__ == "__main__":
    check(sys.argv[1], Path(sys.argv[2]), int(sys.argv[3]))
