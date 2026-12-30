"""Boot the flat NuttX image over the verified Arty DDR loader."""

import re
import time

import bringup
import game
import results


PROMPT = b"nsh> \x1b[K"
EOL = b"\r\n"


def check_shell(port, version):
    banner = EOL + b"NuttShell (NSH) NuttX-" + version + EOL + PROMPT
    game.expect(port, banner, "NuttShell startup")
    print(banner.strip().splitlines()[0].decode("ascii"), flush=True)

    def command(line, answer=b""):
        game.send(port, line + b"\r")
        game.expect(port, line + EOL + answer + PROMPT, line.decode("ascii"))

    command(b"uname -srm", b"NuttX " + version + b" rd32i" + EOL)
    # A returned prompt alone would also accept a stub that never blocked.
    start = time.monotonic()
    command(b"usleep 100000")
    elapsed = time.monotonic() - start
    command(b"echo $?", b"0" + EOL)
    if elapsed < 0.08:
        raise RuntimeError(f"100 ms sleep returned too early ({elapsed:.3f} s)")
    print(f"NuttShell answered uname and woke after {elapsed:.3f} s", flush=True)
    return elapsed


def start_game(port):
    game.send(port, b"doom\r")
    marker = b"ST_Init: Init status bar.\r\n"
    output = port.read_until(marker, size=4096)
    if (
        not output.startswith(b"doom\r\n")
        or b" adding doom1.wad\r\n" not in output
        or PROMPT in output
        or not output.endswith(marker)
    ):
        raise RuntimeError(f"Unexpected Doom startup ending in {output[-128:]!r}")
    return output


def check_startup(port, version, mode):
    if mode in ("nuttx-tbt", "nuttx-library"):
        # The boot page is drawn before NSH announces its prompt.
        game.expect(port, b"TBT 0" + EOL, "TBT launcher")
        if mode == "nuttx-library":
            print("Storage launcher ready. Check the TFT.", flush=True)
            return dict(checks=["launcher_ready"])
        print("Launcher ready. Turn SW3 off and check the TFT.", flush=True)
        return dict(checks=["launcher_ready"])
    if mode == "nuttx-telnet" or mode in bringup.STREAMS:
        daemon = port.read_until(EOL, size=64)
        if not re.fullmatch(rb"telnetd \[\d+:\d+\]\r\n", daemon):
            raise RuntimeError(f"Expected telnetd startup, got {daemon!r}")
    return dict(sleep_round_trip_s=check_shell(port, version))


def prepare(guest, version, out, mode, ask_panel):
    streaming = mode in bringup.STREAMS

    def transfer(port, hardware):
        with results.Run(out, hardware, ask_panel=ask_panel) as run:
            run.metadata.update(guest.identity)
            with game.launch(port, guest) as (load_seconds, _):
                port.timeout = 5
                checks = check_startup(port, version, mode)
                files = {}
                if mode == "nuttx-lcd" or streaming:
                    port.timeout = 30
                    files["startup.uart"] = start_game(port)
                    if streaming:
                        print(
                            "Doom initialized. Run doom-stream doom://10.0.0.1 on the direct peer.",
                            flush=True,
                        )
                    else:
                        print(
                            "Doom reached status bar initialization. Check the LCD for E1M1.",
                            flush=True,
                        )
            run.publish(
                dict(
                    mode=mode,
                    release=version.decode("ascii"),
                    baud=port.baudrate,
                    padded_word_digest=f"{guest.digest:08x}",
                    load_and_verify_s=load_seconds,
                    **checks,
                ),
                files,
            )
        print(f"Receipt {run.path / 'result.json'}", flush=True)

    return transfer
