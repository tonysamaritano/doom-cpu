"""A deterministic Ethernet peer attached only to the simulated MII pins."""

from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import zlib

PROMPT = b"nsh> \x1b[K"
HOST = bytes.fromhex("025244333202")
BOARD = bytes.fromhex("025244333201")
CLIENT = bytes([10, 0, 0, 2])
SERVER = bytes([10, 0, 0, 1])
BROADCAST = b"\xff" * 6
PREAMBLE = b"\x55" * 7 + b"\xd5"
ARP = bytes.fromhex("000108000604")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def checksum(data):
    data += bytes(len(data) % 2)
    value = sum(w[0] for w in struct.iter_unpack("!H", data))
    while value >> 16:
        value = (value >> 16) + (value & 65535)
    return 65535 ^ value


def wire(packet):
    if not packet:
        return b""
    packet = packet.ljust(60, b"\0")
    return (PREAMBLE + packet + struct.pack("<I", zlib.crc32(packet))).hex().encode()


def arp(op, destination):
    return (
        destination
        + HOST
        + b"\x08\x06"
        + ARP
        + struct.pack("!H", op)
        + HOST
        + CLIENT
        + (bytes(6) if op == 1 else BOARD)
        + SERVER
    )


class Peer:
    def __init__(self, proc, service=23):
        self.service = service
        self.proc = proc
        self.ident = 0
        self.port = 49152
        self.seq = 1000
        self.ack = 0

    def exchange(self, payload=b""):
        # Allow a sleeping rdperf task and several 10 ms polling intervals.
        for _ in range(8):
            self.proc.stdin.write(wire(payload) + b"\n")
            self.proc.stdin.flush()
            reply = self.proc.stdout.readline()
            require(reply.startswith(b"MII "), f"Missing pin reply: {reply!r}")
            raw = bytes.fromhex(reply[4:].decode())
            payload = b""
            if not raw:
                continue
            require(72 <= len(raw) <= 1526 and raw.startswith(PREAMBLE), "Bad MII frame")
            data = raw[8:-4]
            require(wire(data) == raw.hex().encode(), "Bad Ethernet FCS")
            require(data[6:12] == BOARD, "Wrong source MAC")
            if data[12:22] == b"\x08\x06" + ARP + b"\x00\x01":
                require(data[38:42] == CLIENT, "Unexpected ARP request")
                payload = arp(2, BOARD)
                continue
            require(data[:6] == HOST, "Wrong destination MAC")
            return data[12:]
        raise RuntimeError("MII peer timed out")

    def ip(self, proto, body):
        self.ident += 1
        hdr = (
            struct.pack("!BBHHHBBH", 69, 0, len(body) + 20, self.ident, 0, 64, proto, 0)
            + CLIENT
            + SERVER
        )
        return (
            BOARD
            + HOST
            + b"\x08\x00"
            + hdr[:10]
            + struct.pack("!H", checksum(hdr))
            + hdr[12:]
            + body
        )

    def receive(self, packet, proto):
        return self.ip_payload(self.exchange(packet), proto)

    @staticmethod
    def ip_payload(data, proto):
        require(data[:3] == b"\x08\x00\x45", f"Expected IPv4: {data.hex()}")
        hdr = data[2:22]
        length = int.from_bytes(hdr[2:4], "big")
        require(
            checksum(hdr) == 0
            and hdr[9] == proto
            and hdr[12:] == SERVER + CLIENT
            and 20 <= length <= len(data) - 2,
            "Invalid IPv4 response",
        )
        return data[22 : length + 2]

    def ping(self):
        answer = self.exchange(arp(1, BROADCAST))
        require(
            answer[:30] == b"\x08\x06" + ARP + b"\x00\x02" + BOARD + SERVER + HOST + CLIENT,
            "Bad ARP reply",
        )
        print("ARP resolved 10.0.0.1", flush=True)
        message = b"\x08\x00\x00\x00\x00\x12\x00\x34" + bytes(range(83))
        request = message[:2] + struct.pack("!H", checksum(message)) + message[4:]
        echo = self.receive(self.ip(1, request), 1)
        require(
            checksum(echo) == 0 and echo[:2] == bytes(2) and echo[4:] == request[4:],
            "Bad ICMP echo",
        )
        print("ICMP echo verified", flush=True)

    def tcp(self, flags, body):
        msg = (
            struct.pack(
                "!HHIIBBHHH", self.port, self.service, self.seq, self.ack, 0x50, flags, 60000, 0, 0
            )
            + body
        )
        self.seq += len(body) + bool(flags & 3)
        csum = checksum(CLIENT + SERVER + struct.pack("!BBH", 0, 6, len(msg)) + msg)
        return self.ip(6, msg[:16] + struct.pack("!H", csum) + msg[18:])

    def segment(self, packet, syn=False):
        return self.check_segment(self.receive(packet, 6), syn)

    def check_segment(self, msg, syn=False):
        require(len(msg) >= 20, "Short TCP segment")
        src, dst, seq, ack, offset, flags = struct.unpack("!HHIIBB", msg[:14])
        start = (offset >> 4) * 4
        require(
            checksum(SERVER + CLIENT + struct.pack("!BBH", 0, 6, len(msg)) + msg) == 0
            and (src, dst) == (self.service, self.port)
            and 20 <= start <= len(msg),
            "Invalid TCP segment",
        )
        data = msg[start:]
        require(flags & 16 and not flags & 4 and ack == self.seq, "Unexpected TCP flags or ACK")
        if syn:
            require(flags == 18, "Missing SYN-ACK")
            self.ack = seq + 1
        else:
            require(seq == self.ack and not flags & 2, "Unexpected server sequence")
        self.ack = (self.ack + len(data) + (flags & 1)) & 0xFFFFFFFF
        return flags, data

    def close(self):
        packet = self.tcp(24, b"exit\r\n")
        for _ in range(6):
            flags, data = self.segment(packet)
            if flags & 1:
                flags, data = self.segment(self.tcp(17, b""))
                require(flags == 16 and not data, "Missing final ACK")
                self.port += 1
                self.ack = 0
                return
            packet = self.tcp(16, b"") if data else b""
        raise RuntimeError("Missing FIN after exit")

    def diagnostics(self, version):
        todo = iter(
            [
                (b"uname -srm", (b"NuttX " + version + b" rd32i",)),
                (b"ps", (b"CPU COMMAND", b"Idle_Task", b"telnetd", b"Telnet_session")),
                (b"free", (b"maxfree", b"Umem")),
                (b"uptime", (b"load average:",)),
                (
                    b"ifconfig",
                    (b"eth0", b"addr:10.0.0.1", b"Mask:255.255.255.252", b"Received", b"Rexmit"),
                ),
                (b"ls /proc/net", (b"stat", b"tcp", b"udp", b"eth0")),
            ]
        )
        self.shell(version, todo)
        self.close()
        # Reuse the first free NuttX session device after the previous exit.
        self.shell(
            version,
            iter([(b"rdperf", (b"cycles ", b" retired ", b" CPI ", b"I requests", b"D requests"))]),
        )
        self.close()

        # A tiny callback pool can accept a third TCP connection while
        # leaving no room to send its banner. Exercise both Mac client modes
        # while the previous sockets are still in TIME_WAIT.
        for options in (
            b"",
            bytes.fromhex("fffb25 fffd03 fffb18 fffb1f fffb20 fffb21 fffb22 fffb27 fffd05"),
        ):
            self.shell(version, iter([(b"", ()), (b"uname -srm", (b"rd32i",))]), options)
            self.close()

    def shell(self, version, todo, options=b""):
        command, expected = b"banner", (b"NuttShell (NSH) NuttX-" + version,)
        packet = self.tcp(2, b"")
        output = b""
        for i in range(128):
            flags, data = self.segment(packet, syn=i == 0)
            require(not flags & 1, "Server closed before NuttShell prompt")
            output += data
            payload = options if i == 0 else b""
            if output.endswith(PROMPT):
                require(
                    all(item in output for item in expected), f"Unexpected {command!r}: {output!r}"
                )
                if command == b"rdperf":
                    check_sample(output)
                print("Telnet verified", command.decode() or "empty line", flush=True)
                command, expected = next(todo, (None, None))
                if command is None:
                    return
                payload = command + b"\r\n"
                output = b""
            packet = self.tcp(24 if payload else 16, payload) if payload or data or i == 0 else b""
        raise RuntimeError("Missing Telnet prompt")


def check_sample(output):
    match = re.search(rb"cycles (\d+) retired (\d+) CPI (\d+)\.(\d{2})", output)
    require(match, "Missing performance sample")
    cycles, retired, whole, hundredths = map(int, match.groups())
    require(
        0 < retired <= cycles
        and (100 * cycles + retired // 2) // retired == 100 * whole + hundredths,
        "Bad CPI",
    )
    for port in (b"I", b"D"):
        counts = re.search(port + rb" requests (\d+) misses (\d+) wait (\d+)", output)
        require(counts, "Missing cache counters")
        requests, misses, wait = map(int, counts.groups())
        require(
            0 < requests <= cycles and misses <= requests and wait <= cycles, "Bad cache sample"
        )


def check_load(uart):
    # No incoming MII frames during the sleep. The worker wakes up on the
    # same ticks a SYSCLK sampler uses, so that sampler reports ~50% here.
    load = re.search(rb"cat /proc/cpuload\r\n +(\d+\.\d)%", uart)
    require(load and 0 < float(load[1]) < 10, f"Unexpected idle CPU load: {uart!r}")

    def percent(task):
        row = re.search(rb"(\d+\.\d)% " + task + rb"\b", uart)
        require(row, f"Missing CPU usage for {task!r}")
        return float(row[1])

    require(percent(b"Idle_Task") > 90, "Sleeping shell should be mostly idle")
    require(0 < percent(b"lpwork") < 1, "Charge actual polling time, including sub-tick work")
    require(percent(b"nsh_main") > 0, "Shell used no CPU")


def test(root, guest, version, scratch):
    dialog = scratch / "telnet.uart"
    turns = [
        (PROMPT, b"usleep 300000\r"),
        (PROMPT, b"cat /proc/cpuload\r"),
        (PROMPT, b"ps\r"),
        (PROMPT, b'time "uname -srm"\r'),
        (PROMPT, b"top -d 1\r"),
        (b"\x1b[J", b"q"),
        (PROMPT, b"echo SERIAL-OK\r"),
    ]
    dialog.write_text("".join(f"{prompt.hex()} {reply.hex()}\n" for prompt, reply in turns))
    cmd = [
        root / "arty-console-net-sim/app/arty_game_sim",
        "--mii",
        "--console",
        guest,
        "--preload",
        "--dialog",
        dialog,
        "--stop-on-line",
        "SERIAL-OK\r",
        "--cycles",
        "240000000",
    ]

    def check_uart(uart):
        require(
            uart.startswith(b"telnetd [")
            and b" sec\r\n" in uart
            and b"%Cpu(s)" in uart
            and b"Idle_Task" in uart
            and b"SERIAL-OK\r\n" in uart,
            f"Bad UART diagnostics: {uart!r}",
        )
        check_load(uart)

    exercise(cmd, root / "arty-console-preload-rom", version, check_uart)


def exercise(cmd, rom, version, check_uart):
    with subprocess.Popen(cmd, cwd=rom, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        try:
            uart = bytearray()
            while True:
                line = proc.stdout.readline()
                require(line, f"Missing NuttShell: {uart!r}")
                if line == b"MII ready\n":
                    break
                uart.extend(line)
            check_uart(uart)
            peer = Peer(proc)
            peer.ping()
            peer.diagnostics(version)
            proc.stdin.write(b"quit\n")
            proc.stdin.flush()
            require(proc.wait(timeout=10) == 0, "Verilator failed")
        finally:
            if proc.poll() is None:
                proc.terminate()


def flash_boot(root, guest, version, scratch, slot):
    sim = root / "arty-flash-net-sim/app/arty_game_sim"
    rom = root / "arty-flash-net-rom"
    image = slot.read_bytes()
    require(image[16:] == guest.read_bytes(), "Slot differs from the tested UART guest")
    pins = scratch / "sw3"
    pins.write_text("initial 128\n")

    def recovery(path, words, *options):
        run = subprocess.run(
            [
                sim,
                "--flash",
                path,
                "--console",
                *options,
                "--stop-on-line",
                "RECOVERY",
                "--cycles",
                "1000000",
            ],
            cwd=rom,
            check=True,
            capture_output=True,
        )
        require(run.stdout == b"RECOVERY\n", f"Bad recovery: {run.stdout!r}")
        require(
            f"Flash words {words}, LCD frames 0, executing 0".encode() in run.stderr.splitlines(),
            f"Unexpected flash access: {run.stderr!r}",
        )

    recovery(slot, 0, "--pins", pins)
    # A length legal in DDR that would wrap the 24-bit NOR address.
    bad = scratch / "bad.bin"
    bad.write_bytes(image[:4] + struct.pack("<II", 0x300000, 0xFFCFFFFF))
    recovery(bad, 2)
    # Force a digest mismatch after the copy, using a short payload.
    bad.write_bytes(image[:4] + struct.pack("<IIII", 4, 0xFFFFFFFB, 0, 1))
    recovery(bad, 5)

    def startup(uart):
        require(
            uart.startswith(b"FLASH OK\ntelnetd [")
            and uart.endswith(b"NuttX-" + version + b"\r\n"),
            f"Failed flash boot: {uart!r}",
        )

    banner = "NuttShell (NSH) NuttX-" + version.decode() + "\r"
    cmd = [
        sim,
        "--flash",
        slot,
        "--mii",
        "--console",
        "--stop-on-line",
        banner,
        "--cycles",
        "240000000",
    ]
    exercise(cmd, rom, version, startup)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        args = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3].encode(), Path(directory)
        if len(sys.argv) == 4:
            test(*args)
        else:
            flash_boot(*args, Path(sys.argv[4]))
