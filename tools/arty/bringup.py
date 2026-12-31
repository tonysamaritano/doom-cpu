"""Select one Arty A7-100T, load volatile test images and check the USB UART."""

import argparse
from pathlib import Path
import re
import subprocess
import sys
import time

import results


ROOT = Path(__file__).resolve().parents[2]
LOCAL_LOADER = ROOT / "build/toolchain/openFPGALoader/bin/openFPGALoader"
STREAMS = ("nuttx-stream", "nuttx-stream-tft")
CONSOLES = {
    "nuttx-telnet": "nuttx-telnet",
    "nuttx-tbt": "nuttx-tbt",
    "nuttx-library": "nuttx-library",
    **dict.fromkeys(STREAMS, "nuttx-doom-stream"),
    "nuttx": "nuttx-nsh",
    "nuttx-recovery": "nuttx-nsh",
    "nuttx-lcd": "nuttx-doom-lcd",
}
DDR_GUESTS = {
    **CONSOLES,
    "e1m1-smoke": "arty-game-smoke",
    "e1m1-cpu": "arty-e1m1-game",
    "e1m1": "arty-e1m1-game-tp1",
    "demo1": "arty-demo1-game-tp1",
    "demo1-cpu": "arty-demo1-game",
    "lcd-bars": "arty-lcd-bars",
    "demo1-lcd": "arty-demo1-game-lcd",
}
DEMO1_MODES = {"demo1": "TP1", "demo1-cpu": "CPU", "demo1-lcd": "LCD"}
LCD_GUESTS = ("lcd-bars", "demo1-lcd")
IMAGES = {
    "lights": "arty-a7-100t-lights",
    "cpu": "arty-a7-100t",
    "rd32imd": "arty-a7-100t-rd32imd",
    "pixels": "arty-a7-100t-pixels",
    "tp1": "arty-a7-100t-tp1",
    "ddr3": "arty-a7-100t-ddr3",
    **dict.fromkeys(DDR_GUESTS, "arty-a7-100t-game"),
    **dict.fromkeys(LCD_GUESTS, "arty-a7-100t-lcd"),
    "nuttx": "arty-a7-100t-console",
    "nuttx-telnet": "arty-a7-100t-console-net",
    "nuttx-stream": "arty-a7-100t-stream",
    "nuttx-stream-tft": "arty-a7-100t-stream-tft",
    "nuttx-tbt": "arty-a7-100t-stream-tft",
    "nuttx-library": "arty-a7-100t-storage-tft",
    "nuttx-recovery": "arty-a7-100t-flash",
    "nuttx-lcd": "arty-a7-100t-console-lcd",
}


def loader(*args):
    program = LOCAL_LOADER if LOCAL_LOADER.is_file() else "openFPGALoader"
    result = subprocess.run(
        [program, *args],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=45,
    )
    if result.returncode:
        raise RuntimeError(result.stdout.strip() or f"loader exited {result.returncode}")
    return result.stdout


def select_board(scan, requested):
    # The Digilent FT2232 is shared by several boards. Only auto-select the
    # Arty product prefix. Always bind subsequent JTAG calls to the same USB serial.
    candidates = re.findall(
        r"0x0403:0x6010[ \t]+FTDI2232[ \t]+Digilent(?: Inc\.?)?[ \t]+(\w+)\b",
        scan,
        re.IGNORECASE,
    )
    matches = [
        s
        for s in candidates
        if s.lower() != "none" and (s == requested if requested else s.startswith("210319"))
    ]
    if len(matches) != 1:
        raise RuntimeError(
            f"Expected one matching Arty, found {len(matches)}. Check J10 and the data cable. "
            "Use --serial with the board's USB serial to select it explicitly."
        )
    return matches[0]


def detect(serial):
    cable = ["-b", "arty_a7_100t", "--usb-serial-num", serial]
    output = loader(*cable, "--detect")
    devices = re.findall(r"^index (\d+):", output, re.MULTILINE)
    ids = re.findall(r"^\s*idcode\s+(0x[0-9a-fA-F]+)\s*$", output, re.MULTILINE)
    if devices != ["0"] or [int(value, 16) for value in ids] != [0x03631093]:
        raise RuntimeError(f"Expected one XC7A100T (0x03631093). JTAG reported\n{output}")
    print(f"Found XC7A100T on Digilent {serial}", flush=True)
    return cable


def uart_port(ports, serial, requested):
    # macOS appends A/B or 0/1 to the USB serial. Linux reports the interface
    # in the location. Never open channel A (JTAG), even via --port.
    matching = [
        port
        for port in ports
        if (port.vid, port.pid, port.serial_number) == (0x0403, 0x6010, serial)
        and not port.device.endswith((serial + "A", serial + "0"))
        and not (port.location or "").endswith(":1.0")
    ]
    if requested:
        matching = [port for port in matching if port.device == requested]
    elif len(matching) > 1:
        matching = [
            port
            for port in matching
            if port.device.endswith((serial + "B", serial + "1"))
            or (port.location or "").endswith(":1.1")
        ]
    if len(matching) == 1:
        return matching[0].device
    return None


def exchange(port, request, expected, *, cpu=False):
    port.write(request)
    reply = port.read(len(expected))
    if reply != expected:
        advice = (
            " Check LD6 for a halted CPU and LD7 for active reset." if cpu and not reply else ""
        )
        offset = next((i for i, b in enumerate(reply) if b != expected[i]), len(reply))
        raise RuntimeError(
            f"UART byte {offset + 1}/{len(expected)} on {port.name}: "
            f"expected {expected[offset : offset + 1]!r}, got {reply[offset : offset + 1]!r}{advice}"
        )


def check_uart(port, image, *, extended=False):
    cpu = image in ("cpu", "rd32imd")
    # Opening the terminal may reset the CPU through JP2. Discard any startup
    # banner and ask the running image to identify itself.
    time.sleep(0.15)
    port.reset_input_buffer()
    if extended:
        # Wait for the whole three-byte response before sending the next
        # block. The CPU has a single RX holding register and no flow control.
        block = bytes(range(256))
        if cpu:
            block = block.replace(b"?", b"")
            rounds = 64
        else:
            rounds = 16
        for _ in range(rounds):
            if cpu:
                exchange(port, b"?", b"OK\n", cpu=True)
            exchange(port, block, block, cpu=cpu)
            block = block[::-1]
        time.sleep(0.05)
        if port.in_waiting:
            raise RuntimeError(f"{image} returned extra UART data on {port.name}")
        checks = f" and {rounds} SRAM checks" if cpu else ""
        print(f"{image} verified {rounds * len(block)} echoed bytes{checks} after reopening UART")
    else:
        for byte in (b"?", b"\x00", b"\xa5", b"\x5a", b"\xff", b"?"):
            expected = b"OK\n" if cpu and byte == b"?" else byte
            exchange(port, byte, expected, cpu=cpu)
        print(f"{image} passed USB UART at 115200 8N1 on {port.name}")


def run(args):
    serial = select_board(loader("--scan-usb"), args.serial)
    if args.mode == "detect":
        detect(serial)
        return

    images = ["lights", "cpu"] if args.mode == "all" else [args.mode]
    check = {
        "lights": "check-arty-a7-lights",
        "rd32imd": "check-arty-a7-rd32imd",
        "pixels": "check-arty-a7-pixels",
        "tp1": "check-arty-a7-tp1",
        "ddr3": "check-arty-a7-ddr3",
    }.get(args.mode, "check-arty-a7")
    guest = DDR_GUESTS.get(args.mode)
    extra = []
    expected = None
    if args.mode in CONSOLES:
        check = "check-arty-ci"
        if not args.boot_installed:
            extra.append(guest)
    elif guest:
        check = "check-arty-lcd" if args.mode in LCD_GUESTS else "check-arty-game"
        extra.append(guest)
        if args.mode in DEMO1_MODES:
            if not args.play:
                extra.append("arty-demo1-reference")
                expected = ROOT / "build/targets/arty-demo1-reference"
        elif args.mode not in ("e1m1-smoke", "lcd-bars"):
            extra.append("arty-e1m1-reference")
            expected = ROOT / "build/targets/arty-e1m1-reference/frame.idx"
    subprocess.run(
        [
            "cmake",
            "--build",
            "--preset",
            "default",
            "--target",
            check,
            *([] if args.uart_only else [IMAGES[i] for i in images]),
            *extra,
        ],
        cwd=ROOT,
        check=True,
    )
    if args.uart_only:
        # The existing configuration cannot be identified over UART. Never
        # attribute this run to a bitstream on disk or mark it verified.
        hardware = {}
        transfer = prepare_guest(args, args.mode, expected, hardware)
        Serial, comports = serial_api()
        path = uart_port(comports(), serial, args.port)
        if not path:
            raise RuntimeError("Cannot identify the selected Arty's UART B")
        with Serial(path, 500000, timeout=1, write_timeout=1, exclusive=True) as port:
            return transfer(port, hardware)
    for image in images:
        run_image(args, image, serial, expected)
        if image == "lights" and args.mode == "all":
            time.sleep(3)


def prepare_guest(args, image, expected, hardware):
    import game

    target = DDR_GUESTS[image]
    directory = ROOT / "build/targets" / target
    program = directory / f"{target}.bin"
    out = directory / "hardware"
    if image in DEMO1_MODES:
        import demo1

        guest = demo1.read_guest(program, DEMO1_MODES[image])
        hardware.update(guest.identity)
        if args.play:
            return demo1.prepare_play(guest, args.lcd_mode)
        return demo1.prepare(
            guest,
            expected,
            out,
            timed=args.timed,
            frame_clocks=image == "demo1" and args.timed,
            frames=demo1.TICS if args.frames is None else args.frames,
            lcd_mode=args.lcd_mode,
            lcd_speed=args.lcd_speed,
            ask_panel=args.ask_panel,
        )
    guest = game.Guest(program)
    hardware.update(guest.identity)
    if image in CONSOLES:
        import nuttx

        release = ROOT / "build/targets/nuttx-arty-a7-100t-boot/release.txt"
        return nuttx.prepare(guest, release.read_bytes().strip(), out, image, args.ask_panel)
    return game.prepare(guest, expected, out, bars=image == "lcd-bars", ask_panel=args.ask_panel)


def serial_api():
    from serial import Serial
    from serial.tools.list_ports import comports

    return Serial, comports


def run_image(args, image, serial, expected):
    if not args.boot_installed:
        serial_port, comports = serial_api()
    target = IMAGES[image]
    bit = ROOT / "build/targets" / target / f"{target}.bit"
    out = bit.parent / "hardware"
    bit, hardware = results.snapshot(bit)
    transfer = None
    if image in DDR_GUESTS and not args.boot_installed:
        transfer = prepare_guest(args, image, expected, hardware)
    cable = detect(serial)
    print(f"Loading {target} into FPGA SRAM", flush=True)
    with results.attempt(out, image, hardware) as stage:
        status = loader(*cable, "--write-sram", bit)
        if not re.search(r"\binit 1 done 1\s*$", status, re.MULTILINE):
            raise RuntimeError(f"Missing FPGA INIT/DONE confirmation\n{status}")
        hardware["programming_verified"] = True
        if args.boot_installed:
            # Opening the UART can reset the board. Only JTAG configuration
            # is verified here. The installed slot has no known guest hash.
            stage("installed_slot")
            print("FPGA configured. Check the panel, then connect the viewer.", flush=True)
            with results.Run(out, hardware, ask_panel=args.ask_panel) as run:
                run.publish(dict(mode=image, boot="installed", checks=["fpga_configuration"]))
            return
        if image == "lights":
            print("Look for LD4 through LD7 chasing. Hold RESET to light all four.", flush=True)
        # macOS can re-enumerate the FTDI device when JTAG releases it.
        stage("find_uart")
        for _ in range(20):
            path = uart_port(comports(), serial, args.port)
            if path:
                break
            time.sleep(0.25)
        else:
            raise RuntimeError("Cannot identify UART B. Check the serial driver or specify --port.")
        baud = 500000 if transfer else 115200
        stage("open_uart")
        with serial_port(path, baud, timeout=1, write_timeout=1, exclusive=True) as port:
            stage("transfer")
            if transfer:
                return transfer(port, hardware)
            if image in ("pixels", "tp1"):
                import pixels

                return pixels.run(port, args.trials, tp1=image == "tp1", hardware=hardware)
            if image == "ddr3":
                import ddr3

                return ddr3.run(port, args.trials, hardware=hardware)
            with results.Run(out, hardware) as run:
                check_uart(port, image)
                checks = ["uart"]
                if args.mode in ("all", "rd32imd"):
                    port.close()
                    port.open()
                    check_uart(port, image, extended=True)
                    checks.append("extended_uart_after_reopen")
                run.publish({"mode": image, "uart": path, "baud": baud, "checks": checks})


def parse_args(argv=None):
    import demo1

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "mode",
        choices=["detect", *IMAGES, "all"],
        default="detect",
        nargs="?",
        help="all runs lights and CPU. tp1 runs the 25 MHz RD32IMD and TP1 benchmark. "
        "nuttx checks NuttShell. nuttx-lcd also launches the LCD game. "
        "nuttx-telnet and stream modes start an unauthenticated shell on 10.0.0.1 (direct cable only). "
        "nuttx-stream drives Pico IO8–IO13. nuttx-stream-tft and nuttx-tbt drive IO2–IO10 and A0–A4. "
        "nuttx-library adds shield SD on IO10–13. Use SW3 and the dedicated cable only. "
        "nuttx-tbt needs SW3 on and stops at the launcher before network shell startup. "
        "Disconnect the other panel. Stream modes need SW3 on for UART boot. "
        "nuttx-recovery tests UART rescue on the flash reader image (hold SW3 on). "
        "ddr3, e1m1, demo1 and nuttx modes overwrite volatile DDR3L. e1m1 (TP1) and e1m1-cpu check the first "
        "320x200 index buffer against DoomGeneric on the host. demo1 (TP1) and demo1-cpu play the recording. "
        "lcd-bars and demo1-lcd use DDR3L and the Pico-LCD-1.3 on shield pins IO8 through IO13.",
    )
    parser.add_argument("--serial", help="exact USB serial of a confirmed Arty A7-100T")
    parser.add_argument(
        "--boot-installed",
        action="store_true",
        help="stream modes only. Load FPGA SRAM, leave UART closed and boot the installed "
        "stream slot with switches off. Only FPGA configuration is verified.",
    )
    parser.add_argument(
        "--uart-only",
        action="store_true",
        help="send NuttShell to the running recovery loader without reconfiguring the FPGA",
    )
    parser.add_argument("--port", help="UART B device on the same USB serial")
    parser.add_argument(
        "--trials", type=int, help="repetitions per CPU or TP1 pixel mode or DDR3 test (default 3)"
    )
    parser.add_argument(
        "--timed", action="store_true", help="time DEMO1 without per-frame validation"
    )
    parser.add_argument(
        "--play",
        action="store_true",
        help="play the full demo1-lcd recording at fast speed and exit. Press BTN0 to restart",
    )
    parser.add_argument(
        "--frames", type=int, choices=(40, 5026), help="DEMO1 length (default 5026)"
    )
    parser.add_argument(
        "--lcd-mode",
        choices=demo1.LCD_MODES,
        help="demo1-lcd uses 240x180 (default), 240x150, 160x120, or 240x200 unscaled",
    )
    parser.add_argument(
        "--lcd-speed",
        choices=demo1.LCD_SPEEDS,
        help="demo1-lcd clocks SPI at 8.125, 16.25, or 32.5 MHz (default)",
    )
    parser.add_argument(
        "--ask-panel",
        action="store_true",
        help="record the operator’s LCD observation (default unknown)",
    )
    args = parser.parse_args(argv)
    if args.boot_installed and (args.mode not in STREAMS or args.port):
        parser.error("--boot-installed requires a stream mode without --port")
    if args.uart_only and args.mode != "nuttx-recovery":
        parser.error("--uart-only requires nuttx-recovery")
    if (args.timed or args.frames) and args.mode not in DEMO1_MODES:
        parser.error("--timed and --frames require demo1, demo1-cpu or demo1-lcd")
    if args.mode == "demo1-lcd":
        args.lcd_mode = args.lcd_mode or "classic"
        args.lcd_speed = args.lcd_speed or "fast"
    elif args.lcd_mode or args.lcd_speed:
        parser.error("--lcd-mode and --lcd-speed require demo1-lcd")
    if args.play:
        if args.mode != "demo1-lcd":
            parser.error("--play requires demo1-lcd")
        if args.timed or args.frames or args.ask_panel:
            parser.error("--play cannot be combined with --timed, --frames or --ask-panel")
        if args.lcd_speed != "fast":
            parser.error("--play requires --lcd-speed fast")
    panel_modes = (*LCD_GUESTS, "nuttx-lcd", "nuttx-tbt", "nuttx-library", *STREAMS)
    if args.ask_panel and args.mode not in panel_modes:
        parser.error(f"--ask-panel requires one of {', '.join(panel_modes)}")
    if args.trials is not None and (args.mode not in ("pixels", "tp1", "ddr3") or args.trials < 1):
        parser.error("--trials requires pixels, tp1 or ddr3 mode and a positive integer")
    return args


if __name__ == "__main__":
    try:
        run(parse_args())
    except (OSError, ImportError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f"Arty bring-up failed: {error}")
