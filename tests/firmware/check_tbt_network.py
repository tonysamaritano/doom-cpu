"""Exercise the inbox and NSH together on an isolated RTL Ethernet link."""

import re
import subprocess
import sys
import tempfile
from collections import deque
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_nuttx_telnet import PROMPT, Peer, require, wire
from check_tbt_storage import BACKGROUND_ERRORS, DEVICE_REDIRECTS, fat32


class Inbox:
    """Drive both passive FTP streams. Only one data segment is in flight."""

    def __init__(self, proc):
        self.control = Peer(proc, 2121)
        self.data = None
        self.closing = False
        self.pending = deque()
        self.replies = b""
        self.uart = b""

    def step(self):
        proc = self.control.proc
        packet = self.pending.popleft() if self.pending else b""
        proc.stdin.write(wire(packet) + b"\n")
        proc.stdin.flush()
        while True:
            line = proc.stdout.readline()
            require(line, "Simulator stopped during upload")
            console, marker, payload = line.partition(b"MII ")
            self.uart += console
            if marker:
                break
        raw = bytes.fromhex(payload.decode())
        if not raw:
            return None
        frame = raw[8:-4]
        require(wire(frame) == raw.hex().encode(), "Bad Ethernet frame")
        tcp = Peer.ip_payload(frame[12:], 6)
        peer = self.control if tcp[2:4] == self.control.port.to_bytes(2, "big") else self.data
        require(peer is not None, "Unexpected connection")
        flags, body = peer.check_segment(tcp, syn=not peer.ack)
        if peer is self.control and flags & 1:
            self.closing = True
            self.pending.append(peer.tcp(17, b""))
        elif body or flags & 3:
            self.pending.append(peer.tcp(16, b""))
        if peer is self.control:
            self.replies += body
        return peer

    def until(self, done):
        for _ in range(600):
            if done(self.step()):
                return
        raise RuntimeError(f"FTP timed out: {self.replies!r}, {self.uart[-160:]!r}")

    def expect(self, code, command=None):
        if command:
            self.pending.append(self.control.tcp(24, command + b"\r\n"))
        self.until(lambda _: b"\r\n" in self.replies)
        line, self.replies = self.replies.split(b"\r\n", 1)
        print(line.decode(), flush=True)
        require(line.startswith(code + b" "), f"Expected {code!r}")
        return line

    def upload(self, blob):
        self.control.ping()
        self.pending.append(self.control.tcp(2, b""))
        self.expect(b"220")
        self.expect(b"230", b"USER anonymous")
        self.expect(b"200", b"TYPE I")
        passive = self.expect(b"229", b"EPSV")
        port = int(re.search(rb"\|\|\|(\d+)\|", passive)[1])
        self.expect(b"150", b"STOR DOOM1.WAD")
        self.data = Peer(self.control.proc, port)
        self.data.port += 1
        self.pending.append(self.data.tcp(2, b""))
        self.until(lambda peer: peer is self.data)
        for start in range(0, len(blob), 512):
            self.pending.append(self.data.tcp(24, blob[start : start + 512]))
            self.until(lambda peer: peer is self.data)
            if start == 0:
                # Pause between data segments, with STOR in progress. NSH must
                # reject all redirects and return a usable prompt each time.
                peer = Peer(self.control.proc)
                peer.port += 3
                peer.shell(b"", iter(shell_errors()))
                peer.close()
        self.pending.append(self.data.tcp(17, b""))
        self.expect(b"226")
        self.expect(b"221", b"QUIT")
        self.until(lambda peer: self.closing and not self.pending and peer is self.control)
        # The FTP reply precedes the asynchronous Home redraw and read-only
        # remount. Run the link idle for 32 full MII polling intervals.
        for _ in range(32):
            self.step()


def shell_errors():
    for command in DEVICE_REDIRECTS:
        yield command, (b"nsh: echo: open failed: 6\r\n",)
    for command in BACKGROUND_ERRORS:
        yield command, (b"nsh: sh: launch failed: ",)
    yield b"echo READY", (b"READY\r\n",)


def check(root, guest, wad):
    with tempfile.TemporaryDirectory(dir=guest.parent) as tmp:
        pins, card, dialog = (Path(tmp) / name for name in ("pins", "sd", "dialog"))
        fat32(card)
        pins.write_text("initial 8\n")
        # The asynchronous FTP banner can share a line with the prompt.
        # A separate echo gives the runner an exact UART line to stop on.
        ready = b"FTP ready 2121 IWAD ONLY\r\n"
        dialog.write_text(
            f"{PROMPT.hex()} {b'cd /mnt/sd'.hex()}0d\n"
            f"{PROMPT.hex()} {b'doom transfer'.hex()}0d\n"
            f"{ready.hex()} {b'echo ONLINE'.hex()}0d\n"
        )
        cmd = [
            root / "arty-storage-tft-sim/app/arty_game_sim",
            "--sd",
            card,
            "--meter-fixture",
            "--flash",
            guest,
            "--mii",
            "--console",
            guest,
            "--preload",
            "--pins",
            pins,
            "--dialog",
            dialog,
            "--stop-on-line",
            "ONLINE\r",
            "--cycles",
            "180000000",
        ]
        rom = root / "arty-console-preload-rom"
        with subprocess.Popen(cmd, cwd=rom, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
            try:
                in_card = False
                for line in proc.stdout:
                    if line.startswith(b"/mnt/sd ") and b"doom transfer" in line:
                        in_card = True
                    if line == b"MII ready\n":
                        break
                else:
                    raise RuntimeError("No FTP listener")
                require(in_card, "serial shell was not in the card directory during transfer")
                Inbox(proc).upload(wad.read_bytes()[:17921])
                peer = Peer(proc)
                peer.port += 2
                peer.shell(
                    b"",
                    iter(
                        [
                            *shell_errors(),
                            (b"cat /etc/init.d/rcS", (b"telnetd &",)),
                            (b"cd /mnt/sd", (b"/mnt/sd \x1b[1;36mUAC",)),
                            (b"cd DOOMOS", (b"/mnt/sd/DOOMOS \x1b",)),
                            (b"ls -l", (b"17921 DOOM1.WAD",)),
                            (b"echo RECALL", (b"RECALL\r\n",)),
                            (b"\x1b[A", (b"RECALL\r\n",)),
                            (b"ec\t TAB", (b"TAB\r\n",)),
                        ]
                    ),
                )
                peer.close()
                proc.stdin.write(b"quit\n")
                proc.stdin.flush()
                require(proc.wait(timeout=10) == 0, "Verilator failed")
            finally:
                if proc.poll() is None:
                    proc.terminate()


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
